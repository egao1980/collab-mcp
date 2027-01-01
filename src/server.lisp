(in-package #:collab-mcp)

(defparameter *version* #.(asdf:component-version (asdf:find-system "collab-mcp"))
  "collab-mcp's version, from the .asd at build time.")

(defun make-collab-server (store &key (name "collab-mcp") (version *version*))
  "An MCP server with one tool, collab, over STORE (any collab-protocol store)."
  (check-type name string)
  (check-type version string)
  (let ((server (make-instance 'mcp-protocol:mcp-server :name name :version version)))
    (mcp-protocol:register-tool
     server
     (collab-mcp/tool:make-collab-tool store :server-name name :server-version version))
    server))

;;; The HTTP server: the collab tool over streamable HTTP at /mcp with bearer
;;; tokens, GET /health without one, and state files for status / stop.

(defvar *default-port* 7392
  "The port START-SERVER and serve use when none is given.")

(defparameter +state-files+ '("server.port" "server.host" "server.pid" "server.version"))

(defclass collab-server ()
  ((host :initarg :host :reader collab-server-host
         :documentation "The first address listened on: the one in the URL.")
   (hosts :initarg :hosts :reader collab-server-hosts
          :documentation "Every address listened on, HOST first.")
   (port :initarg :port :reader collab-server-port)
   (https :initarg :https :reader collab-server-https
          :documentation "The http-server-protocol servers, one per address.")
   (state-dir :initarg :state-dir :initform nil :reader collab-server-state-dir))
  (:documentation "A running collab-mcp HTTP server (START-SERVER)."))

(defun url-host (host)
  "HOST as a URL or Host header names it: an IPv6 address in brackets."
  (if (and (find #\: host) (char/= #\[ (char host 0)))
      (format nil "[~A]" host)
      host))

(defun server-url (host port)
  (format nil "http://~A:~D/mcp" (url-host host) port))

(defun collab-server-url (server)
  "http://HOST:PORT/mcp of SERVER."
  (server-url (collab-server-host server) (collab-server-port server)))

(defmethod print-object ((server collab-server) stream)
  (print-unreadable-object (server stream :type t)
    (format stream "~A" (collab-server-url server))))

(defun health-body ()
  (format nil "collab-mcp ~A~%" *version*))

(defun collab-app (mcp-app)
  "MCP-APP behind GET /health, which tells only the version."
  (lambda (env)
    (if (and (eq (getf env :request-method) :get)
             (equal (getf env :path-info) "/health"))
        (list 200 '(:content-type "text/plain; charset=utf-8") (list (health-body)))
        (funcall mcp-app env))))

(defun state-file (dir name)
  (merge-pathnames name (uiop:ensure-directory-pathname dir)))

(defun write-state-files (dir host port)
  (ensure-directories-exist (uiop:ensure-directory-pathname dir))
  (loop for name in +state-files+
        for value in (list port host (sysinfo-protocol:current-pid) *version*)
        do (with-open-file (out (state-file dir name) :direction :output
                                                      :if-exists :supersede :external-format :utf-8)
             (format out "~A~%" value))))

(defun remove-state-files (dir)
  (dolist (name +state-files+)
    (let ((file (state-file dir name)))
      (when (probe-file file)
        (delete-file file)))))

(defun read-state-file (dir name)
  "The first line of state file NAME in DIR, trimmed, or NIL."
  (let ((file (state-file dir name)))
    (when (probe-file file)
      (with-open-file (in file :external-format :utf-8)
        (let ((line (read-line in nil)))
          (and line (string-trim '(#\Space #\Tab #\Return) line)))))))

(defun read-state-integer (dir name)
  "State file NAME in DIR as an integer, or NIL."
  (let ((text (read-state-file dir name)))
    (and text (parse-integer text :junk-allowed t))))

(defun start-server (store &key (host "127.0.0.1") hosts (port *default-port*) tokens token-file
                             allow-hosts state-dir)
  "Serve the collab tool over STORE at /mcp on HOST and each of HOSTS (more
addresses, e.g. a LAN address), all on PORT (0: a free one, then the same for
all). Never all interfaces unless one is named.
No token by default: every caller is anonymous, the lane and host it states
are taken as given. TOKENS (an alist token → principal) or TOKEN-FILE turn on
bearer tokens: without a known one a request is 401.
The Host / Origin guard is always on: it admits localhost, 127.0.0.1, [::1],
each address listened on and each name of ALLOW-HOSTS (\"name\" or
\"name:port\"; without a port, PORT). GET /health is outside it and tells only
the version. STATE-DIR: write server.port, server.host, server.pid and
server.version there. → a COLLAB-SERVER."
  (check-type host string)
  (check-type port (integer 0 65535))
  (check-type hosts list)
  (check-type allow-hosts list)
  (let* ((tokens (cond (tokens tokens)
                       (token-file (read-token-file token-file))))
         (addresses (remove-duplicates (cons host hosts) :test #'string-equal :from-end t))
         (mcp-app (apply #'mcp-backend-streamable-http:make-mcp-app
                         (make-collab-server store)
                         :path "/mcp"
                         ;; the transport's default ids need a secrets-protocol backend
                         :session-id-function (lambda () (random-hex 24))
                         :allowed-hosts (append (mapcar #'url-host addresses) allow-hosts)
                         (when tokens
                           (list :authenticate
                                 (mcp-backend-streamable-http:bearer-authenticator tokens)))))
         (app (collab-app mcp-app))
         (https '()))
    (handler-bind ((error (lambda (c)
                            (declare (ignore c))
                            (mapc #'http-server-protocol:stop https))))
      (dolist (address addresses)
        (let ((http (http-server-protocol:serve
                     app
                     :host address :port port
                     :backend (or http-server-protocol:*http-server-backend*
                                  (http-server-backend-async:make-async-backend)))))
          (push http https)
          (setf port (http-server-protocol:server-port http)))))
    (let ((server (make-instance 'collab-server
                                 :host host
                                 :hosts addresses
                                 :port port
                                 :https (nreverse https)
                                 :state-dir state-dir)))
      (when state-dir
        (write-state-files state-dir host port))
      server)))

(defun stop-server (server)
  "Stop SERVER on every address and remove its state files. → NIL"
  (unwind-protect (mapc #'http-server-protocol:stop (collab-server-https server))
    (when (collab-server-state-dir server)
      (remove-state-files (collab-server-state-dir server))))
  nil)

(defun collab-server-running-p (server)
  "True while every address of SERVER still serves."
  (every #'http-server-protocol:running-p (collab-server-https server)))

(defun default-state-dir ()
  "$XDG_STATE_HOME/collab-mcp/, else ~/.local/state/collab-mcp/."
  (let ((xdg (process-protocol:environment-variable "XDG_STATE_HOME")))
    (if (and xdg (plusp (length xdg)))
        (merge-pathnames "collab-mcp/" (uiop:ensure-directory-pathname xdg))
        (merge-pathnames ".local/state/collab-mcp/" (user-homedir-pathname)))))

(defmacro with-client-http (() &body body)
  "Use Java HTTP on ABCL and a fresh libuv client loop, closed after BODY, elsewhere."
  #+abcl
  `(let ((http-protocol:*http-backend* (http-backend-java:make-java-backend)))
     ,@body)
  #-abcl
  (let ((eb (gensym "EB"))
        (el (gensym "EL")))
    `(let* ((,eb (event-backend-libuv:make-libuv-backend))
            (http-backend-async:*event-backend-maker* (lambda () ,eb))
            (event-protocol:*event-backend* ,eb)
            (,el (event-protocol:make-event-loop ,eb)))
       (unwind-protect
            (event-protocol:with-event-loop-var (,el)
              (let ((http-protocol:*http-backend* (http-backend-async:make-async-backend)))
                ,@body))
         (event-protocol:close-event-loop ,eb ,el)))))

(defun health-check (host port)
  "The body of GET /health on HOST:PORT, with an HTTP client of its own
(http-backend-async on a libuv loop), or NIL when nothing answers."
  (with-client-http ()
    (handler-case
        (let ((body (http-protocol:response-body
                     (http:get (format nil "http://~A:~D/health" host port)))))
          (if (stringp body) body (encoding-protocol:decode-octets body :encoding :utf-8)))
      (http-protocol:http-error () nil))))

(defun server-status (&key (state-dir (default-state-dir)))
  "(:STATE :UP :URL url :PID pid :VERSION version) when /health on the port
recorded in STATE-DIR answers collab-mcp, else (:STATE :DOWN)."
  (let* ((host (read-state-file state-dir "server.host"))
         (port (read-state-integer state-dir "server.port"))
         (pid (read-state-integer state-dir "server.pid"))
         (body (and host port
                    (health-check (if (member host '("0.0.0.0" "::") :test #'string=)
                                      "127.0.0.1"
                                      host)
                                  port)))
         (prefix "collab-mcp "))
    (if (and body (> (length body) (length prefix)) (string= prefix body :end2 (length prefix)))
        (list :state :up
              :url (server-url host port)
              :pid pid
              :version (string-trim '(#\Space #\Return #\Newline) (subseq body (length prefix))))
        (list :state :down))))
