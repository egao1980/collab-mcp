(in-package #:collab-mcp)

;;; The HTTP server: the collab tool over streamable HTTP at /mcp with bearer
;;; tokens, GET /health without one, and state files for status / stop.

(defvar *default-port* 7392
  "The port START-SERVER and serve use when none is given.")

(defparameter +state-files+ '("server.port" "server.host" "server.pid" "server.version"))

(defclass collab-server ()
  ((host :initarg :host :reader collab-server-host)
   (port :initarg :port :reader collab-server-port)
   (http :initarg :http :reader collab-server-http
         :documentation "The http-server-protocol server.")
   (state-dir :initarg :state-dir :initform nil :reader collab-server-state-dir))
  (:documentation "A running collab-mcp HTTP server (START-SERVER)."))

(defun server-url (host port)
  (format nil "http://~A:~D/mcp" host port))

(defun collab-server-url (server)
  "http://HOST:PORT/mcp of SERVER."
  (server-url (collab-server-host server) (collab-server-port server)))

(defmethod print-object ((server collab-server) stream)
  (print-unreadable-object (server stream :type t)
    (format stream "~A" (collab-server-url server))))

(defun health-body ()
  (format nil "collab-mcp ~A~%" *version*))

(defun collab-app (mcp-app)
  "MCP-APP behind GET /health, which needs no token."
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

(defun start-server (store &key (host "127.0.0.1") (port *default-port*) tokens token-file
                             state-dir allowed-hosts)
  "Serve the collab tool over STORE on HOST:PORT (0: a free port) at /mcp.
TOKENS: an alist token → principal; without it, read from TOKEN-FILE. A
request without a known bearer token is 401; GET /health needs none.
ALLOWED-HOSTS goes to the transport's Host / Origin guard. STATE-DIR: write
server.port, server.host, server.pid and server.version there. → a COLLAB-SERVER."
  (check-type host string)
  (check-type port (integer 0 65535))
  (let ((tokens (cond (tokens tokens)
                      (token-file (read-token-file token-file))
                      (t (error "start-server needs :tokens or :token-file")))))
    (let* ((mcp-app (apply #'mcp-backend-streamable-http:make-mcp-app
                           (make-collab-server store)
                           :path "/mcp"
                           :authenticate (mcp-backend-streamable-http:bearer-authenticator tokens)
                           ;; the transport's default ids need a secrets-protocol backend
                           :session-id-function (lambda () (random-hex 24))
                           (when allowed-hosts (list :allowed-hosts allowed-hosts))))
           (http (http-server-protocol:serve
                  (collab-app mcp-app)
                  :host host :port port
                  :backend (or http-server-protocol:*http-server-backend*
                               (http-server-backend-async:make-async-backend))))
           (server (make-instance 'collab-server
                                  :host host
                                  :port (http-server-protocol:server-port http)
                                  :http http
                                  :state-dir state-dir)))
      (when state-dir
        (write-state-files state-dir host (collab-server-port server)))
      server)))

(defun stop-server (server)
  "Stop SERVER and remove its state files. → NIL"
  (unwind-protect (http-server-protocol:stop (collab-server-http server))
    (when (collab-server-state-dir server)
      (remove-state-files (collab-server-state-dir server))))
  nil)

(defun default-state-dir ()
  "$XDG_STATE_HOME/collab-mcp/, else ~/.local/state/collab-mcp/."
  (let ((xdg (process-protocol:environment-variable "XDG_STATE_HOME")))
    (if (and xdg (plusp (length xdg)))
        (merge-pathnames "collab-mcp/" (uiop:ensure-directory-pathname xdg))
        (merge-pathnames ".local/state/collab-mcp/" (user-homedir-pathname)))))

(defmacro with-client-http (() &body body)
  "BODY with an HTTP client of its own: http-backend-async on a fresh libuv loop."
  (let ((eb (gensym "EB")))
    `(let* ((,eb (event-backend-libuv:make-libuv-backend))
            (http-backend-async:*event-backend-maker* (lambda () ,eb))
            (event-protocol:*event-backend* ,eb))
       (event-protocol:with-event-loop-var ((event-protocol:make-event-loop ,eb))
         (let ((http-protocol:*http-backend* (http-backend-async:make-async-backend)))
           ,@body)))))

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
