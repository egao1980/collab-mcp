(in-package #:collab-mcp/tests)

;;; One real socket: streamable HTTP on loopback with a bearer token.

(defmacro with-async-http (() &body body)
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

(defmacro with-http-collab ((server &rest start-args) &body body)
  "BODY with SERVER a collab server on a free loopback port over a fresh store."
  `(let* ((*now* 1000)
          (*store* (make-store))
          (,server (collab-mcp:start-server *store* :port 0 ,@start-args)))
     (unwind-protect (with-async-http () ,@body)
       (collab-mcp:stop-server ,server))))

(defun http-status (method url &key headers (body ""))
  "The HTTP status of one request; an error status is an answer too."
  (handler-case
      (http-protocol:response-status
       (ecase method
         (:get (http:get url :headers headers))
         (:post (http:post url :headers headers :data body :data-type :text))))
    (http-protocol:http-status-error (e)
      (http-protocol:http-status-error-status e))))

(defun http-body (url)
  (let ((body (http-protocol:response-body (http:get url))))
    (if (stringp body) body (babel:octets-to-string body :encoding :utf-8))))

(defparameter +initialize+
  "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-11-25\",\"capabilities\":{},\"clientInfo\":{\"name\":\"t\",\"version\":\"0\"}}}")

(deftest http-serves-the-tool-with-a-token
  (with-http-collab (server :tokens '(("tok-mac" . "mac") ("tok-win" . "win")))
    (let ((url (collab-mcp:collab-server-url server)))
      (ok (equal "127.0.0.1" (collab-mcp:collab-server-host server)) "loopback by default")
      (ok (plusp (collab-mcp:collab-server-port server)))
      (ok (equal (format nil "http://127.0.0.1:~d/mcp" (collab-mcp:collab-server-port server)) url))
      (testing "with the token: the tool, and the token's principal"
        (let ((*client* (mcp-protocol:mcp-connect :url url :era :legacy :name "collab-mcp-test"
                                                  :headers '(("Authorization" . "Bearer tok-win")))))
          (mcp-protocol:mcp-initialize *client*)
          (let ((hello (ok-call "hello" "host" "win" "os" "windows" "offers" (obj "os" "windows"))))
            (ok (equal "win" (jget hello "principal")))
            (ok (equal "windows" (jget hello "host" "offers" "os"))))
          (ok (equal "windows" (collab-protocol:host-os (collab-protocol:find-host *store* "win"))))
          (ok (tool-error-p "unknown-op" "nope"))))
      (testing "without it, or with a wrong one: 401"
        (let ((json '(("Content-Type" . "application/json")
                      ("Accept" . "application/json, text/event-stream"))))
          (ok (= 401 (http-status :post url :headers json :body +initialize+)))
          (ok (= 401 (http-status :post url :headers (cons '("Authorization" . "Bearer tok-nope") json)
                                  :body +initialize+)))
          (ok (= 200 (http-status :post url :headers (cons '("Authorization" . "Bearer tok-mac") json)
                                  :body +initialize+)))))
      (testing "health needs no token and tells only the version"
        (let ((health (format nil "http://127.0.0.1:~d/health" (collab-mcp:collab-server-port server))))
          (ok (= 200 (http-status :get health)))
          (ok (equal (format nil "collab-mcp ~a" (asdf:component-version (asdf:find-system "collab-mcp")))
                     (string-right-trim '(#\Newline #\Return) (http-body health)))))))))

(deftest http-reads-tokens-from-a-file
  (with-temp-dir (dir "tokens")
    (let ((file (merge-pathnames "token" dir)))
      (with-open-file (out file :direction :output)
        (format out "# collab tokens~%tok-a mac~%~%tok-b  win~%"))
      (with-http-collab (server :token-file file)
        (let ((*client* (mcp-protocol:mcp-connect :url (collab-mcp:collab-server-url server)
                                                  :era :legacy :name "collab-mcp-test"
                                                  :headers '(("Authorization" . "Bearer tok-b")))))
          (mcp-protocol:mcp-initialize *client*)
          (ok (equal "win" (jget (ok-call "hello" "host" "win") "principal"))))))))
