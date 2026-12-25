(in-package #:collab-mcp)

;;; The command line: collab-mcp serve | status | stop, the shape of
;;; lisp-mcp's shared server. MAIN returns an exit status and never quits.

(defparameter +usage+
  "usage: collab-mcp serve [--host H] [--port N] [--token-file F] [--state-dir D] [--log F] [--allowed-host NAME]...
       collab-mcp status [--state-dir D]
       collab-mcp stop [--state-dir D]")

(defparameter +commands+ '(("serve" . :serve) ("status" . :status) ("stop" . :stop)))

(defun cli-option (name kind help &rest keys)
  (apply #'stack-cli:make-option :name name :long name :kind kind :help help keys))

(defun command-spec (command)
  "The cli-protocol command of COMMAND (:SERVE, :STATUS or :STOP)."
  (let ((state-dir (cli-option "state-dir" :string "State directory (server.port, server.pid, token)")))
    (stack-cli:make-command
     :name (format nil "collab-mcp ~(~A~)" command)
     :version *version*
     :options
     (if (eq command :serve)
         (list (cli-option "host" :string "Address to listen on (default 127.0.0.1)")
               (cli-option "port" :integer "Port, 0 to 65535 (default 7392)")
               (cli-option "token-file" :string "Bearer tokens (default STATE-DIR/token)")
               state-dir
               (cli-option "log" :string "Append the server's notes to FILE")
               (cli-option "allowed-host" :list "A Host / Origin name the server accepts; repeatable"
                                          :key :allowed-hosts))
         (list state-dir)))))

(defun parse-command-line (args)
  "ARGS (no program name) → (values command options): COMMAND :SERVE, :STATUS
or :STOP, OPTIONS a plist of the options given. Anything else: USAGE-ERROR."
  (when (null args)
    (error 'usage-error :reason "no command"))
  (let ((command (cdr (assoc (first args) +commands+ :test #'string=))))
    (unless command
      (error 'usage-error :reason (format nil "unknown command ~A" (first args))))
    (multiple-value-bind (options free)
        (handler-case (stack-cli:parse (command-spec command) (rest args))
          (stack-cli:cli-error (e)
            (error 'usage-error :reason (princ-to-string e))))
      (when free
        (error 'usage-error :reason (format nil "unexpected argument ~A" (first free))))
      (let ((given (loop for (k v) on options by #'cddr
                         when v nconc (list k v))))
        (let ((port (getf given :port)))
          (when (and port (not (typep port '(integer 0 65535))))
            (error 'usage-error :reason (format nil "--port ~A is not 0 to 65535" port))))
        (values command given)))))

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

(defun send-signal (pid force)
  "Ask process PID to end (SIGTERM), or with FORCE kill it (SIGKILL). → the
exit code. process-protocol signals only its own children, so this runs
kill(1) / taskkill through process-protocol:run."
  (process-protocol:run
   (if (process-protocol:windows-p)
       (append (list "taskkill" "/PID" (princ-to-string pid)) (when force (list "/F")))
       (list "kill" (if force "-KILL" "-TERM") (princ-to-string pid)))))

(defun wait-for-exit (pid seconds)
  "True when PID is gone within SECONDS."
  (loop repeat (* 10 seconds)
        unless (sysinfo-protocol:pid-exists-p pid) return t
        do (sleep 0.1)
        finally (return (not (sysinfo-protocol:pid-exists-p pid)))))

(defun stop-command (options)
  (let* ((dir (options-state-dir options))
         (status (server-status :state-dir dir))
         (pid (getf status :pid)))
    (cond ((not (eq (getf status :state) :up))
           (remove-state-files dir)
           (format t "collab-mcp: not running~%"))
          (t
           (when (and pid (/= pid (sysinfo-protocol:current-pid)))
             (send-signal pid nil)
             (unless (wait-for-exit pid 10)
               (send-signal pid t)
               (wait-for-exit pid 5)))
           (remove-state-files dir)
           (format t "collab-mcp: stopped pid ~A~%" pid)))
    0))

;;; serve

(defun note (stream format &rest arguments)
  (apply #'format stream format arguments)
  (terpri stream)
  (force-output stream))

(defun serve-until-signal (server log)
  "Block until SIGTERM or SIGINT, then stop SERVER."
  (let* ((stop nil)
         (handler (lambda (signum) (declare (ignore signum)) (setf stop t)))
         (saved (when (process-protocol:signals-supported-p)
                  (loop for name in '(:term :int)
                        collect (cons name (process-protocol:get-signal name))
                        do (process-protocol:set-signal name handler)))))
    (unwind-protect
         (handler-case
             (loop until stop
                   while (http-server-protocol:running-p (collab-server-http server))
                   do (sleep 0.5))
           (process-protocol:user-interrupt () nil))
      (loop for (name . old) in saved
            do (process-protocol:set-signal name old))
      (note log "collab-mcp: stopping")
      (stop-server server))))

(defun serve-command (options)
  (let* ((dir (options-state-dir options))
         (token-file (or (getf options :token-file) (merge-pathnames "token" dir)))
         (log-file (getf options :log))
         (log (if log-file
                  (open (uiop:ensure-pathname log-file :ensure-directories-exist t)
                        :direction :output :if-exists :append :if-does-not-exist :create
                        :external-format :utf-8)
                  *error-output*)))
    (unwind-protect
         (let* ((tokens (ensure-token-file token-file))
                ;; slice 1: a memory store; records are lost on restart
                (server (apply #'start-server (collab-protocol:make-memory-store)
                               :tokens tokens :state-dir dir
                               (pick options :host :port :allowed-hosts))))
           (note log "collab-mcp ~A: up on ~A, pid ~A" *version* (collab-server-url server)
                 (sysinfo-protocol:current-pid))
           (serve-until-signal server log)
           0)
      (when log-file (close log)))))

(defun main (args)
  "Run the command line ARGS (no program name). → the exit status: 0, 2 for a
usage error, 3 when status finds no server. Never quits."
  (handler-case
      (multiple-value-bind (command options) (parse-command-line args)
        (ecase command
          (:serve (serve-command options))
          (:status (status-command options))
          (:stop (stop-command options))))
    (usage-error (e)
      (format *error-output* "collab-mcp: ~A~%~A~%" e +usage+)
      2)))
