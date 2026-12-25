(in-package #:collab-mcp/tests)

;;; collab-mcp#4: serve --db, the call client, --version

(defun write-token-file (dir token principal)
  (let ((path (merge-pathnames "token" dir)))
    (with-open-file (out path :direction :output :if-exists :supersede)
      (format out "~A ~A~%" token principal))
    path))

(defun json-out (text)
  "The JSON object a call printed."
  (json-protocol:decode (string-trim '(#\Space #\Newline) text)))

(deftest parse-command-line-reads-db-and-call
  (multiple-value-bind (command options)
      (collab-mcp:parse-command-line '("serve" "--db" "/s/collab.db"))
    (ok (eq :serve command))
    (ok (equal "/s/collab.db" (getf options :db))))
  (multiple-value-bind (command options)
      (collab-mcp:parse-command-line
       '("call" "reserve" "repo=json-protocol" "version=0.4.0" "next:=true"
         "pids:=[1,2]" "--timeout" "5" "--state-dir" "/s/" "text=a=b"))
    (ok (eq :call command))
    (ok (equal "reserve" (getf options :op)))
    (ok (equal 5 (getf options :timeout)))
    (ok (equal "/s/" (getf options :state-dir)))
    (let ((args (getf options :arguments)))
      (ok (equal '("repo" "version" "next" "pids" "text") (mapcar #'car args)))
      (ok (equal "json-protocol" (cdr (assoc "repo" args :test #'string=))))
      (ok (equal "0.4.0" (cdr (assoc "version" args :test #'string=)))
          "key=value is always a string")
      (ok (eq t (cdr (assoc "next" args :test #'string=))) "key:=json is JSON")
      (ok (equalp #(1 2) (cdr (assoc "pids" args :test #'string=))))
      (ok (equal "a=b" (cdr (assoc "text" args :test #'string=))))))
  (multiple-value-bind (command options)
      (collab-mcp:parse-command-line '("call" "ops" "--url" "http://127.0.0.1:1/mcp" "--token-file" "/s/t"))
    (ok (eq :call command))
    (ok (equal "http://127.0.0.1:1/mcp" (getf options :url)))
    (ok (equal "/s/t" (getf options :token-file)))
    (ok (null (getf options :arguments))))
  (testing "usage errors"
    (ok (signals (collab-mcp:parse-command-line '("call")) 'collab-mcp:usage-error) "no op")
    (ok (signals (collab-mcp:parse-command-line '("call" "who" "repo")) 'collab-mcp:usage-error)
        "a pair without =")
    (ok (signals (collab-mcp:parse-command-line '("call" "who" "=x")) 'collab-mcp:usage-error)
        "an empty key")
    (ok (signals (collab-mcp:parse-command-line '("call" "who" "n:=[1,")) 'collab-mcp:usage-error)
        "bad JSON after :=")
    (ok (signals (collab-mcp:parse-command-line '("status" "--db" "x")) 'collab-mcp:usage-error)
        "--db is serve's")))

(deftest open-store-keeps-records-in-the-db-file
  (with-temp-dir (dir "db")
    (let ((db (namestring (merge-pathnames "collab.db" dir))))
      (let ((store (collab-mcp:open-store :db db)))
        (unwind-protect
             (collab-protocol:post-message store :everyone :notice "kept")
          (collab-mcp:close-store store)))
      (ok (probe-file db))
      (let ((store (collab-mcp:open-store :db db)))
        (unwind-protect
             (ok (equal '("kept")
                        (mapcar #'collab-protocol:message-text
                                (collab-protocol:read-messages store))))
          (collab-mcp:close-store store))))
    (testing "no db: a memory store"
      (let ((store (collab-mcp:open-store)))
        (ok (typep store 'collab-protocol:collab-store))
        (collab-mcp:close-store store)))))

(deftest call-talks-to-the-server-in-the-state-dir
  (with-temp-dir (dir "call")
    (let* ((token-file (write-token-file dir "sekrit" "mac"))
           (tf (namestring token-file))
           (server (collab-mcp:start-server (make-store) :port 0 :token-file token-file
                                                         :state-dir dir))
           (sd (namestring dir)))
      (unwind-protect
           (progn
             (testing "ok: 0 and the result JSON on stdout"
               (multiple-value-bind (status out)
                   (run-main (list "call" "hello" "--state-dir" sd "--token-file" tf "host=mac"))
                 (ok (= 0 status))
                 (ok (equal "mac" (jget (json-out out) "principal")))))
             (ok (= 0 (run-main (list "call" "reserve" "--state-dir" sd "--token-file" tf
                                      "repo=r" "version=0.1.0" "lane=a"))))
             (testing "refused: 4 and the tool error JSON on stdout"
               (multiple-value-bind (status out)
                   (run-main (list "call" "reserve" "--state-dir" sd "--token-file" tf
                                   "repo=r" "version=0.1.0" "lane=b"))
                 (ok (= 4 status))
                 (ok (equal "version-held" (jget (json-out out) "error")))
                 (ok (search "a" (jget (json-out out) "message")))))
             (testing "bad arguments are a refusal too"
               (ok (= 4 (run-main (list "call" "reserv" "--state-dir" sd "--token-file" tf)))))
             (testing "no token or a wrong one, to a server that wants one: 5"
               (multiple-value-bind (status out err)
                   (run-main (list "call" "ops" "--state-dir" sd))
                 (ok (= 5 status))
                 (ok (string= "" out))
                 (ok (search "401" err)))
               (let ((bad (merge-pathnames "bad-token" dir)))
                 (with-open-file (out bad :direction :output :if-exists :supersede)
                   (format out "nope me~%"))
                 (multiple-value-bind (status out err)
                     (run-main (list "call" "ops" "--state-dir" sd "--token-file" (namestring bad)))
                   (ok (= 5 status))
                   (ok (string= "" out))
                   (ok (search "401" err)))))
             (testing "--url instead of the state dir"
               (ok (= 0 (run-main (list "call" "ops" "--url" (collab-mcp:collab-server-url server)
                                        "--token-file" tf))))))
        (collab-mcp:stop-server server)))
    (testing "nothing listening: 3, nothing on stdout"
      (multiple-value-bind (status out) (run-main (list "call" "ops" "--state-dir" (namestring dir)))
        (ok (= 3 status))
        (ok (string= "" out))))
    (testing "a closed port given by --url: 3"
      (ok (= 3 (run-main (list "call" "ops" "--url" "http://127.0.0.1:9/mcp")))))))

(deftest main-prints-the-version
  (multiple-value-bind (status out) (run-main '("--version"))
    (ok (= 0 status))
    (ok (equal (format nil "collab-mcp ~A" (asdf:component-version (asdf:find-system "collab-mcp")))
               (string-trim '(#\Newline) out))))
  (ok (fboundp 'collab-mcp:toplevel)))
