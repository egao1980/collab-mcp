(in-package #:collab-mcp/tests)

;;; Tokens

(deftest read-token-file-parses-token-principal-lines
  (with-temp-dir (dir "read")
    (let ((file (merge-pathnames "token" dir)))
      (with-open-file (out file :direction :output)
        (format out "# comment~%tok-a mac~%~%  tok-b   win  ~%"))
      (ok (equal '(("tok-a" . "mac") ("tok-b" . "win")) (collab-mcp:read-token-file file))))
    (testing "a line without a principal"
      (let ((file (merge-pathnames "bad" dir)))
        (with-open-file (out file :direction :output)
          (format out "tok-a mac~%tok-b~%"))
        (ok (signals (collab-mcp:read-token-file file) 'collab-mcp:token-file-error))
        (handler-case (collab-mcp:read-token-file file)
          (collab-mcp:token-file-error (e)
            (ok (equal 2 (collab-mcp:token-file-error-line e)))
            (ok (equal (namestring file) (namestring (collab-mcp:token-file-error-path e))))))))
    (testing "no token at all"
      (let ((file (merge-pathnames "empty" dir)))
        (with-open-file (out file :direction :output)
          (format out "# nothing~%"))
        (ok (signals (collab-mcp:read-token-file file) 'collab-mcp:token-file-error))))
    (testing "a missing file"
      (ok (signals (collab-mcp:read-token-file (merge-pathnames "absent" dir))
              'collab-mcp:token-file-error)))))

(deftest ensure-token-file-makes-one-token
  (with-temp-dir (dir "ensure")
    (let* ((file (merge-pathnames "sub/token" dir))
           (tokens (collab-mcp:ensure-token-file file)))
      (ok (probe-file file))
      (ok (= 1 (length tokens)))
      (ok (equal "local" (cdr (first tokens))))
      (let ((token (car (first tokens))))
        (ok (= 64 (length token)))
        (ok (every (lambda (c) (find c "0123456789abcdef")) token)))
      (testing "an existing file is read, not replaced"
        (ok (equal tokens (collab-mcp:ensure-token-file file)))
        (ok (equal tokens (collab-mcp:read-token-file file)))))))

;;; Command line

(deftest parse-command-line-reads-serve-options
  (multiple-value-bind (command options)
      (collab-mcp:parse-command-line
       '("serve" "--host" "0.0.0.0" "--port" "7400" "--token-file" "/s/token"
         "--state-dir" "/s/" "--log" "/s/server.log"
         "--allow-host" "mac.lan" "--allow-host" "mac.lan:7400"))
    (ok (eq :serve command))
    (ok (equal '("0.0.0.0") (getf options :hosts)))
    (ok (equal 7400 (getf options :port)))
    (ok (equal "/s/token" (getf options :token-file)))
    (ok (equal "/s/" (getf options :state-dir)))
    (ok (equal "/s/server.log" (getf options :log)))
    (ok (equal '("mac.lan" "mac.lan:7400") (getf options :allow-hosts))))
  (ok (eq :status (collab-mcp:parse-command-line '("status"))))
  (ok (eq :stop (collab-mcp:parse-command-line '("stop" "--state-dir" "/s/"))))
  (testing "usage errors"
    (ok (signals (collab-mcp:parse-command-line '()) 'collab-mcp:usage-error))
    (ok (signals (collab-mcp:parse-command-line '("frob")) 'collab-mcp:usage-error))
    (ok (signals (collab-mcp:parse-command-line '("serve" "--port" "x")) 'collab-mcp:usage-error))
    (ok (signals (collab-mcp:parse-command-line '("serve" "--port" "70000")) 'collab-mcp:usage-error))
    (ok (signals (collab-mcp:parse-command-line '("serve" "--port")) 'collab-mcp:usage-error))
    (ok (signals (collab-mcp:parse-command-line '("serve" "--colour" "red")) 'collab-mcp:usage-error))
    (ok (signals (collab-mcp:parse-command-line '("status" "--host" "h")) 'collab-mcp:usage-error)
        "status takes only --state-dir")))

(deftest default-state-dir-and-port
  (ok (= 7392 collab-mcp:*default-port*))
  (let ((dir (collab-mcp:default-state-dir)))
    (ok (uiop:directory-pathname-p dir))
    (ok (equal "collab-mcp" (car (last (pathname-directory dir)))))))

(defun run-main (args)
  "→ (values exit-status stdout stderr) of COLLAB-MCP:MAIN on ARGS."
  (let* ((err (make-string-output-stream))
         (status nil)
         (out (with-output-to-string (*standard-output*)
                (let ((*error-output* err))
                  (setf status (collab-mcp:main args))))))
    (values status out (get-output-stream-string err))))

(deftest status-and-stop-follow-the-state-dir
  (with-temp-dir (dir "state")
    (testing "nothing started: down"
      (ok (eq :down (getf (collab-mcp:server-status :state-dir dir) :state)))
      (multiple-value-bind (status out) (run-main (list "status" "--state-dir" (namestring dir)))
        (ok (= 3 status))
        (ok (search "down" out)))
      (multiple-value-bind (status out) (run-main (list "stop" "--state-dir" (namestring dir)))
        (ok (= 0 status))
        (ok (search "not running" out))))
    (let ((server (collab-mcp:start-server (make-store) :port 0 :tokens '(("t" . "me")) :state-dir dir)))
      (unwind-protect
           (progn
             ;; no HTTP client bound here: status brings its own, as the command line does
             (let ((st (collab-mcp:server-status :state-dir dir)))
               (ok (eq :up (getf st :state)))
               (ok (equal (collab-mcp:collab-server-url server) (getf st :url)))
               (ok (equal (asdf:component-version (asdf:find-system "collab-mcp")) (getf st :version)))
               (ok (integerp (getf st :pid)))
               (ok (plusp (getf st :pid))))
             (multiple-value-bind (status out) (run-main (list "status" "--state-dir" (namestring dir)))
               (ok (= 0 status))
               (ok (search "up" out))
               (ok (search (collab-mcp:collab-server-url server) out))))
        (collab-mcp:stop-server server)))
    (testing "stopped: down again, state files gone"
      (ok (eq :down (getf (collab-mcp:server-status :state-dir dir) :state)))
      (ok (null (probe-file (merge-pathnames "server.port" dir)))))))

(defun stop-recorded-process (ignore-term)
  "Stop a separate child once its TERM disposition is set. Reap it ourselves
so a container without an init process never retains a zombie."
  (with-temp-dir (dir "stop")
    (let* ((script (if ignore-term "trap '' TERM; echo ready; exec sleep 60"
                       "echo ready; exec sleep 60"))
           (child (process-protocol:launch (list "sh" "-c" script)
                                           :input :inherit :output :stream :error-output :inherit))
           (pid (process-protocol:pid child))
           (reaper (concurrency-protocol:make-thread (lambda () (process-protocol:wait child))))
           (server nil))
      (unwind-protect
           (progn
             (with-open-stream (out (process-protocol:stdout child))
               (unless (equal "ready" (read-line out nil))
                 (error "Test process exited before startup")))
             (setf server (collab-mcp:start-server (make-store) :port 0 :tokens '(("t" . "me"))
                                                                :state-dir dir))
             (with-open-file (out (merge-pathnames "server.pid" dir) :direction :output
                                                                     :if-exists :supersede)
               (format out "~D~%" pid))
             (let ((start (get-internal-real-time)))
               (multiple-value-bind (status out) (run-main (list "stop" "--state-dir" (namestring dir)))
                 (values status out
                         (not (process-protocol:pid-alive-p pid))
                         (null (probe-file (merge-pathnames "server.port" dir)))
                         (/ (- (get-internal-real-time) start) internal-time-units-per-second)))))
        (when (process-protocol:pid-alive-p pid)
          (process-protocol:kill child :force t))
        (concurrency-protocol:join-thread reaper)
        (when server (collab-mcp:stop-server server))))))

(deftest stop-ends-a-separate-process
  (if (process-protocol:windows-p)
      (skip "needs POSIX sh and signals")
      (testing "TERM: the process ends at once"
        (multiple-value-bind (status out gone state-gone seconds) (stop-recorded-process nil)
          (ok (= 0 status))
          (ok (search "stopped" out))
          (ok gone)
          (ok state-gone)
          (ok (< seconds 5)))))
  (unless (process-protocol:windows-p)
    (testing "TERM ignored: KILL after 10 s"
      (multiple-value-bind (status out gone state-gone seconds)
          (stop-recorded-process t)
        (ok (= 0 status))
        (ok (search "stopped" out))
        (ok gone)
        (ok state-gone)
        (ok (<= 10 seconds 16))))))

(deftest stop-without-a-recorded-pid-keeps-the-state
  (with-temp-dir (dir "stop-no-pid")
    (let ((server (collab-mcp:start-server (make-store) :port 0 :tokens '(("t" . "me"))
                                                        :state-dir dir)))
      (unwind-protect
           (progn
             (delete-file (merge-pathnames "server.pid" dir))
             (multiple-value-bind (status out err) (run-main (list "stop" "--state-dir" (namestring dir)))
               (ok (= 1 status))
               (ok (not (search "stopped" out)))
               (ok (search "pid" err))
               (ok (probe-file (merge-pathnames "server.port" dir)) "state files kept")
               (ok (eq :up (getf (collab-mcp:server-status :state-dir dir) :state)))))
        (collab-mcp:stop-server server)))))

(deftest main-reports-usage-errors
  (multiple-value-bind (status out err) (run-main '("frob"))
    (ok (= 2 status))
    (ok (equal "" out))
    (ok (search "serve" err) "the usage names the commands")
    (ok (search "status" err))
    (ok (search "stop" err)))
  (ok (= 2 (run-main '("serve" "--port" "x")))))
