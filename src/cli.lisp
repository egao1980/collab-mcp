(in-package #:collab-mcp)

;;; The command line: collab-mcp serve | status | stop, the shape of
;;; lisp-mcp's shared server. MAIN returns an exit status and never quits.

(defparameter +usage+
  "usage: collab-mcp serve [--host ADDR]... [--allow-host NAME]... [--port N] [--token-file F] [--state-dir D] [--db FILE] [--log F]
       collab-mcp status [--state-dir D]
       collab-mcp stop [--state-dir D]
       collab-mcp call OP [--url U] [--state-dir D] [--token-file F] [--timeout S] [key=string | key:=json]...
       collab-mcp --version
serve listens on 127.0.0.1 and each --host; no token unless --token-file.
call's server: --url, else --state-dir's, else $COLLAB_URL, else the default state dir's.")

(defparameter +commands+
  '(("serve" . :serve) ("status" . :status) ("stop" . :stop) ("call" . :call)))

(defun cli-option (name kind help &rest keys)
  (apply #'stack-cli:make-option :name name :long name :kind kind :help help keys))

(defun command-spec (command)
  "The cli-protocol command of COMMAND (:SERVE, :STATUS, :STOP or :CALL)."
  (let ((state-dir (cli-option "state-dir" :string "State directory (server.port, server.pid, ...)")))
    (stack-cli:make-command
     :name (format nil "collab-mcp ~(~A~)" command)
     :version *version*
     :options
     (ecase command
       (:serve
        (list (cli-option "host" :list "Another address to listen on, besides 127.0.0.1; repeatable"
                                 :key :hosts)
              (cli-option "allow-host" :list "Another Host / Origin name to admit (e.g. NAME.local); repeatable"
                                       :key :allow-hosts)
              (cli-option "port" :integer "Port, 0 to 65535 (default 7392)")
              (cli-option "token-file" :string "Require bearer tokens: TOKEN PRINCIPAL lines (default: no token)")
              state-dir
              (cli-option "db" :string "Keep records in this SQLite file (default: in memory)")
              (cli-option "log" :string "Append the server's notes to FILE")))
       (:call
        (list state-dir
              (cli-option "url" :string "The server's /mcp URL (default: $COLLAB_URL or the state dir's)")
              (cli-option "token-file" :string "Send the first token of this file (default: no token)")
              (cli-option "timeout" :integer "Seconds to wait for the answer (default 30)")))
       ((:status :stop) (list state-dir))))))

(defun parse-call-pair (text)
  "KEY=VALUE → (KEY . \"VALUE\"); KEY:=JSON → (KEY . decoded JSON)."
  (let ((eq (position #\= text)))
    (when (or (null eq) (zerop eq) (and (= eq 1) (char= #\: (char text 0))))
      (error 'usage-error :reason (format nil "~A is not key=value or key:=json" text)))
    (if (char= #\: (char text (1- eq)))
        (cons (subseq text 0 (1- eq))
              (handler-case (json-protocol:decode (subseq text (1+ eq)))
                (error (e)
                  (error 'usage-error :reason (format nil "~A: not JSON (~A)" text e)))))
        (cons (subseq text 0 eq) (subseq text (1+ eq))))))

(defun parse-command-line (args)
  "ARGS (no program name) → (values command options): COMMAND :SERVE, :STATUS,
:STOP, :CALL or :VERSION, OPTIONS a plist of the options given. For :CALL,
OPTIONS also has :OP and :ARGUMENTS, an alist (name . value) in order: a
key=value pair gives a string, key:=json the decoded JSON. Anything else:
USAGE-ERROR."
  (when (null args)
    (error 'usage-error :reason "no command"))
  (when (member (first args) '("--version" "-V") :test #'string=)
    (when (rest args)
      (error 'usage-error :reason (format nil "unexpected argument ~A" (second args))))
    (return-from parse-command-line (values :version nil)))
  (let ((command (cdr (assoc (first args) +commands+ :test #'string=))))
    (unless command
      (error 'usage-error :reason (format nil "unknown command ~A" (first args))))
    (multiple-value-bind (options free)
        (handler-case (stack-cli:parse (command-spec command) (rest args))
          (stack-cli:cli-error (e)
            (error 'usage-error :reason (princ-to-string e))))
      (let ((given (loop for (k v) on options by #'cddr
                         when v nconc (list k v))))
        (let ((port (getf given :port)))
          (when (and port (not (typep port '(integer 0 65535))))
            (error 'usage-error :reason (format nil "--port ~A is not 0 to 65535" port))))
        (let ((timeout (getf given :timeout)))
          (when (and timeout (not (typep timeout '(integer 1 3600))))
            (error 'usage-error :reason (format nil "--timeout ~A is not 1 to 3600" timeout))))
        (cond ((eq command :call)
               (when (null free)
                 (error 'usage-error :reason "call needs an op"))
               (values command
                       (list* :op (first free)
                              :arguments (mapcar #'parse-call-pair (rest free))
                              given)))
              (free
               (error 'usage-error :reason (format nil "unexpected argument ~A" (first free))))
              (t (values command given)))))))

(defun options-state-dir (options)
  (let ((dir (getf options :state-dir)))
    (if dir (uiop:ensure-directory-pathname dir) (default-state-dir))))

;;; status

(defun status-command (options)
  (let ((status (server-status :state-dir (options-state-dir options))))
    (cond ((eq (getf status :state) :up)
           (format t "collab-mcp ~A: up on ~A, pid ~A~%"
                   (getf status :version) (getf status :url) (getf status :pid))
           0)
          (t
           (format t "collab-mcp: down~%")
           3))))

;;; stop

(defun wait-for-exit (pid seconds)
  "True when PID is gone within SECONDS."
  ;; Probing a PID and scheduling the next poll both cost time.
  (loop with deadline = (+ (get-internal-real-time)
                           (* seconds internal-time-units-per-second))
        unless (process-protocol:pid-alive-p pid) return t
        do (let ((left (- deadline (get-internal-real-time))))
             (when (<= left 0) (return nil))
             (sleep (min 1/10 (/ left internal-time-units-per-second))))))

(defun stop-command (options)
  "Stop the server recorded in the state dir. → 0 stopped or not running, 1 up
but no other process to signal (no pid recorded, or this process)."
  (let* ((dir (options-state-dir options))
         (status (server-status :state-dir dir))
         (pid (getf status :pid)))
    (cond ((not (eq (getf status :state) :up))
           (remove-state-files dir)
           (format t "collab-mcp: not running~%")
           0)
          ((or (null pid) (= pid (sysinfo-protocol:current-pid)))
           ;; nothing to signal: keep the state files, so status still finds it
           (format *error-output* "collab-mcp: up on ~A, but ~:[no pid is recorded in ~A~;the recorded pid is this process~*~]; not stopped~%"
                   (getf status :url) pid (namestring dir))
           1)
          (t
           (when (and (process-protocol:pid-alive-p pid)
                      (process-protocol:signal-pid pid :term)
                      (not (wait-for-exit pid 10))
                      (process-protocol:signal-pid pid :kill)
                      (not (wait-for-exit pid 5)))
             (format *error-output* "collab-mcp: pid ~D did not exit~%" pid)
             (return-from stop-command 1))
           (remove-state-files dir)
           (format t "collab-mcp: stopped pid ~A~%" pid)
           0))))

;;; serve

(defun note (stream format &rest arguments)
  (apply #'format stream format arguments)
  (terpri stream)
  (force-output stream))

(defun serve-until-signal (server log)
  "Block until SIGTERM or SIGINT, or until SERVER stops serving, then stop SERVER."
  (let* ((stop nil)
         (handler (lambda (signum) (declare (ignore signum)) (setf stop t)))
         (saved (when (process-protocol:signals-supported-p)
                  (loop for name in '(:term :int)
                        collect (cons name (process-protocol:get-signal name))
                        do (process-protocol:set-signal name handler)))))
    (unwind-protect
         (handler-case
             (loop until stop
                   while (collab-server-running-p server)
                   do (sleep 0.5))
           (process-protocol:user-interrupt () nil))
      (loop for (name . old) in saved
            do (process-protocol:set-signal name old))
      (note log "collab-mcp: stopping")
      (stop-server server))))

(defun open-store (&key db)
  "The store serve uses: a collab-backend-sql store on the SQLite file DB, or
without DB a memory store (records are lost on restart). Close it with
CLOSE-STORE."
  (if db
      (collab-backend-sql:make-sql-store
       :database-name (let ((path (etypecase db
                                    (pathname db)
                                    (string (uiop:parse-native-namestring db)))))
                        (ensure-directories-exist path)
                        (uiop:native-namestring path)))
      (collab-protocol:make-memory-store)))

(defun close-store (store)
  "Close a store from OPEN-STORE. → NIL"
  (when (typep store 'collab-backend-sql:sql-store)
    (collab-backend-sql:close-store store))
  nil)

(defvar *on-serve* nil
  "NIL, or a function serve calls with the COLLAB-SERVER once it listens
(embedding, tests). STOP-SERVER on it ends serve.")

(defun serve-command (options)
  (let* ((dir (options-state-dir options))
         (token-file (getf options :token-file))
         (log-file (getf options :log))
         (log (if log-file
                  (open (uiop:ensure-pathname log-file :ensure-directories-exist t)
                        :direction :output :if-exists :append :if-does-not-exist :create
                        :external-format :utf-8)
                  *error-output*)))
    (unwind-protect
         (let* ((tokens (and token-file (ensure-token-file token-file)))
                (store (open-store :db (getf options :db))))
           (unwind-protect
                (let ((server (apply #'start-server store
                                     :tokens tokens :state-dir dir
                                     (loop for (key value) on options by #'cddr
                                           when (member key '(:hosts :port :allow-hosts))
                                             append (list key value)))))
                  (note log "collab-mcp ~A: up on ~A, pid ~A, store ~A" *version*
                        (collab-server-url server) (sysinfo-protocol:current-pid)
                        (or (getf options :db) "in memory"))
                  (note log "collab-mcp: listening on ~{~A~^, ~} port ~D; Host names admitted besides those: ~:[none~;~:*~{~A~^, ~}~]"
                        (collab-server-hosts server) (collab-server-port server)
                        (getf options :allow-hosts))
                  (if tokens
                      (note log "collab-mcp: bearer tokens from ~A" token-file)
                      (note log "collab-mcp: no token: anyone who can reach the port can read and write"))
                  (when *on-serve* (funcall *on-serve* server))
                  (serve-until-signal server log)
                  0)
             (close-store store)))
      (when log-file (close log)))))

(defun recorded-url (dir)
  "The /mcp URL of the server recorded in state directory DIR, or NIL."
  (let ((host (read-state-file dir "server.host"))
        (port (read-state-integer dir "server.port")))
    (and host port
         (server-url (if (member host '("0.0.0.0" "::") :test #'string=) "127.0.0.1" host)
                     port))))

(defun call-timeout (options)
  "--timeout, else 30 s; a wait gets its own timeout plus 10 s."
  (or (getf options :timeout)
      (let ((wait (and (equal (getf options :op) "wait")
                       (cdr (assoc "timeout" (getf options :arguments) :test #'string=)))))
        (if (realp wait) (max 30 (+ (ceiling wait) 10)) 30))))

(defun call-url (options)
  "The /mcp URL call talks to: --url, else the server recorded in --state-dir,
else $COLLAB_URL, else the server recorded in the default state dir."
  (let ((env (uiop:getenv "COLLAB_URL")))
    (cond ((getf options :url))
          ((getf options :state-dir) (recorded-url (options-state-dir options)))
          ((and env (plusp (length env))) env)
          (t (recorded-url (options-state-dir options))))))

(defun call-command (options)
  "Call the collab tool once. → 0 done, 4 refused (a tool error), 3 no server
answers, 5 the token or the protocol failed. The result JSON goes to stdout."
  (let* ((dir (options-state-dir options))
         (url (call-url options))
         (token-file (getf options :token-file)))
    (flet ((fail (status fmt &rest args)
             (format *error-output* "collab-mcp call: ~?~%" fmt args)
             (return-from call-command status)))
      (unless url
        (fail 3 "no server recorded in ~A and no COLLAB_URL" (namestring dir)))
      (let ((token (and token-file
                        (handler-case (car (first (read-token-file token-file)))
                          (token-file-error (e) (fail 5 "~A" e)))))
            (arguments (make-hash-table :test 'equal)))
        (when (and token-file (null token))
          (fail 5 "the token file has no token"))
        (loop for (key . value) in (getf options :arguments)
              do (setf (gethash key arguments) value))
        (setf (gethash "op" arguments) (getf options :op))
        (with-client-http ()
          (handler-case
              (let ((client (mcp-protocol:mcp-connect
                             :url url :name "collab-mcp call" :era :legacy
                             :headers (when token
                                        `(("Authorization" . ,(format nil "Bearer ~A" token)))))))
                (mcp-protocol:mcp-initialize client)
                (let* ((result (mcp-protocol:call-tool client "collab" arguments
                                                       :timeout (call-timeout options)))
                       (data (gethash "structuredContent" result)))
                  (write-line (if data
                                  (json-protocol:encode data)
                                  ;; a reading: text only
                                  (gethash "text" (elt (gethash "content" result) 0))))
                  (if (eq (gethash "isError" result) t) 4 0)))
            (http-protocol:http-connection-error (e) (fail 3 "~A: ~A" url e))
            (http-protocol:http-timeout-error (e) (fail 3 "~A: ~A" url e))
            (mcp-protocol:mcp-timeout (e) (fail 3 "~A: ~A" url e))
            (mcp-protocol:mcp-error (e)
              ;; mcp-protocol 0.13 reports a failed connection as an mcp-error too
              (fail (if (typep (mcp-protocol:mcp-error-cause e) 'rpc-protocol:rpc-transport-error) 3 5)
                    "~A: ~A" url e))
            (http-protocol:http-error (e) (fail 5 "~A: ~A" url e))))))))

(defun main (args)
  "Run the command line ARGS (no program name). → the exit status: 0, 1 when
stop finds a server it cannot signal, 2 for a usage error, 3 when status or
call finds no server, 4 when call is refused, 5 when call's token or protocol
fails. Never quits."
  (handler-case
      (multiple-value-bind (command options) (parse-command-line args)
        (ecase command
          (:version (format t "collab-mcp ~A~%" *version*) 0)
          (:serve (serve-command options))
          (:status (status-command options))
          (:stop (stop-command options))
          (:call (call-command options))))
    (usage-error (e)
      (format *error-output* "collab-mcp: ~A~%~A~%" e +usage+)
      2)))

(defun toplevel ()
  "Entry point of a saved executable (cl-repo bundle): run MAIN on the
program's arguments and quit with its status."
  (uiop:quit (main (uiop:command-line-arguments)) t))
