(in-package #:collab-mcp/tests)

;;; collab-mcp#10: no token by default, --host, --allow-host; the Host / Origin guard stays.

(defparameter +json-headers+
  '(("Content-Type" . "application/json")
    ("Accept" . "application/json, text/event-stream")))

(defun initialize-status (url &rest headers)
  "The HTTP status of an initialize POST to URL with HEADERS (pairs) added."
  ;; Java HttpClient supplies its own Host. For explicit Host checks, send
  ;; the fixture through the HTTP server suite's loopback client.
  #+abcl
  (when (assoc "Host" headers :test #'string-equal)
    (let* ((port (parse-integer url :start (1+ (position #\: url :from-end t)) :junk-allowed t))
           (request (with-output-to-string (out)
                      (flet ((line (s) (write-string s out) (write-char #\Return out) (write-char #\Linefeed out)))
                        (line "POST /mcp HTTP/1.1")
                        (dolist (pair (append headers +json-headers+))
                          (line (format nil "~a: ~a" (car pair) (cdr pair))))
                        (line "Connection: close")
                        (line (format nil "Content-Length: ~d" (length (babel:string-to-octets +initialize+ :encoding :utf-8))))
                        (line "")
                        (write-string +initialize+ out))))
           (reply (http-server-protocol/tests/raw:raw-exchange port request)))
      (return-from initialize-status
        (parse-integer reply :start (1+ (position #\Space reply)) :junk-allowed t))))
  (http-status :post url :headers (append headers +json-headers+) :body +initialize+))

(deftest no-token-by-default
  (with-temp-dir (dir "notoken")
    (with-http-collab (server :state-dir dir)
      (let ((*client* (mcp-protocol:mcp-connect :url (collab-mcp:collab-server-url server)
                                                :era :legacy :name "collab-mcp-test")))
        (mcp-protocol:mcp-initialize *client*)
        (let ((hello (ok-call "hello" "host" "mac")))
          (ok (equal "mac" (jget hello "host" "id")) "the host a caller states is taken as given")
          (ok (eq :null (jget hello "principal")) "no token, no principal")))
      (ok (equal '("127.0.0.1") (collab-mcp:collab-server-hosts server))
          "loopback only, never all interfaces")
      (ok (null (probe-file (merge-pathnames "token" dir))) "no token file is made"))))

(deftest guard-refuses-foreign-host-and-origin-without-a-token
  (with-http-collab (server)
    (let ((url (collab-mcp:collab-server-url server)))
      (ok (= 200 (initialize-status url)))
      (ok (= 403 (initialize-status url '("Host" . "evil.example"))) "foreign Host")
      (ok (= 403 (initialize-status url '("Origin" . "http://evil.example"))) "foreign Origin")
      (ok (= 403 (initialize-status url (cons "Host" (format nil "mini-me.local:~d"
                                                            (collab-mcp:collab-server-port server)))))
          "a .local name is not admitted unless allowed"))))

(deftest allow-host-admits-a-local-name
  (with-http-collab (server :allow-hosts '("mini-me.local"))
    (let* ((url (collab-mcp:collab-server-url server))
           (port (collab-mcp:collab-server-port server))
           (local (format nil "mini-me.local:~d" port)))
      (ok (= 200 (initialize-status url (cons "Host" local))))
      (ok (= 200 (initialize-status url (cons "Host" local)
                                    (cons "Origin" (format nil "http://~a" local)))))
      (ok (= 403 (initialize-status url (cons "Host" (format nil "other.local:~d" port)))))
      (ok (= 403 (initialize-status url (cons "Host" "mini-me.local:1"))) "another port")
      (ok (= 403 (initialize-status url '("Origin" . "http://evil.example")))))))

(deftest host-listens-on-a-second-address
  (with-http-collab (server :hosts '("::1"))
    (let ((port (collab-mcp:collab-server-port server)))
      (ok (equal '("127.0.0.1" "::1") (collab-mcp:collab-server-hosts server)))
      (ok (= 200 (http-status :get (format nil "http://[::1]:~d/health" port))))
      (let ((*client* (mcp-protocol:mcp-connect :url (format nil "http://[::1]:~d/mcp" port)
                                                :era :legacy :name "collab-mcp-test")))
        (mcp-protocol:mcp-initialize *client*)
        (ok (equal "v6" (jget (ok-call "hello" "host" "v6") "host" "id"))))
      (ok (= 200 (http-status :get (format nil "http://127.0.0.1:~d/health" port)))
          "loopback still serves"))))

(deftest token-file-stays-an-option
  (with-temp-dir (dir "tok")
    (let ((file (write-token-file dir "sekrit" "mac")))
      (with-http-collab (server :token-file file)
        (let ((url (collab-mcp:collab-server-url server)))
          (ok (= 401 (initialize-status url)))
          (ok (= 200 (initialize-status url '("Authorization" . "Bearer sekrit")))))))))

(deftest parse-command-line-reads-lan-options
  (multiple-value-bind (command options)
      (collab-mcp:parse-command-line
       '("serve" "--host" "192.168.1.5" "--host" "::1"
         "--allow-host" "mini-me.local" "--allow-host" "mini-me"))
    (ok (eq :serve command))
    (ok (equal '("192.168.1.5" "::1") (getf options :hosts)))
    (ok (equal '("mini-me.local" "mini-me") (getf options :allow-hosts)))
    (ok (null (getf options :token-file))))
  (ok (signals (collab-mcp:parse-command-line '("serve" "--allowed-host" "x"))
          'collab-mcp:usage-error)
      "the option is --allow-host"))

(defun serve-in-thread (args)
  "Run MAIN on (serve . ARGS) in a thread. → (values thread server) once it listens."
  (let* ((box nil)
         (hook (lambda (server) (setf box server)))
         (thread (concurrency-protocol:make-thread
                  (lambda ()
                    (let ((collab-mcp:*on-serve* hook)
                          (*error-output* (make-broadcast-stream)))
                      (collab-mcp:main (cons "serve" args))))
                  :name "collab-mcp serve test")))
    (loop repeat 200 until box do (sleep 0.05))
    (values thread box)))

(deftest serve-and-call-without-a-token
  (with-temp-dir (dir "serve")
    (multiple-value-bind (thread server)
        (serve-in-thread (list "--port" "0" "--state-dir" (namestring dir)
                               "--host" "::1" "--allow-host" "mini-me.local"))
      (ok server "serve came up")
      (unwind-protect
           (let* ((port (collab-mcp:collab-server-port server))
                  (v6 (format nil "http://[::1]:~d/mcp" port)))
             (ok (null (probe-file (merge-pathnames "token" dir))) "serve made no token file")
             (multiple-value-bind (status out)
                 (run-main (list "call" "hello" "--state-dir" (namestring dir) "host=mac"))
               (ok (= 0 status))
               (ok (equal "mac" (jget (json-out out) "host" "id"))))
             (multiple-value-bind (status out)
                 (run-main (list "call" "hello" "--url" v6 "host=win"))
               (ok (= 0 status) "--url on the second address")
               (ok (equal "win" (jget (json-out out) "host" "id")))))
        (collab-mcp:stop-server server)
        (concurrency-protocol:join-thread thread :timeout 10)))))
