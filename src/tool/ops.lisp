(in-package #:collab-mcp/tool)

;;; The op catalog. Each op is one DEFINE-OP: its name, its arguments (name,
;;; type, :required) and a body. RUN-OP reads and checks every argument before
;;; the body runs, so a refused call never reaches the store.

(defparameter *version* #.(asdf:component-version (asdf:find-system "collab-mcp"))
  "collab-mcp's version, from the .asd at build time.")

(defvar *server-name* "collab-mcp"
  "The name HELLO reports: MAKE-COLLAB-TOOL's, bound for each call.")

(defvar *server-version* *version*
  "The version HELLO reports: MAKE-COLLAB-TOOL's, bound for each call.")

(defstruct (op (:constructor make-op (name arguments function)))
  (name "" :type string)
  (arguments '() :type list)            ; (json-name keyword type required-p) ...
  (function nil :type function))        ; (store args) → result data

(defvar *ops* (make-array 0 :adjustable t :fill-pointer t)
  "The ops in definition order.")

(defun find-op (name)
  (and (stringp name) (find name *ops* :key #'op-name :test #'string=)))

(defun register-op (op)
  (let ((at (position (op-name op) *ops* :key #'op-name :test #'string=)))
    (if at
        (setf (aref *ops* at) op)
        (vector-push-extend op *ops*))
    (op-name op)))

(defun collab-ops ()
  "The op names of the collab tool, in catalog order."
  (map 'list #'op-name *ops*))

(defun ops-json ()
  (map 'vector #'op-name *ops*))

(defmacro define-op (name (&rest specs) &body body)
  "Define op NAME. SPECS: (var type [:required]); VAR is bound in BODY to the
decoded value (NIL when not given), and ARGS to the plist of the given
arguments only, for PICK. STORE is the store."
  (let ((vars (mapcar #'first specs)))
    `(register-op
      (make-op ,name
               ',(loop for (var type . flags) in specs
                       collect (list (string-downcase (symbol-name var))
                                     (intern (symbol-name var) :keyword)
                                     type
                                     (and (member :required flags) t)))
               (lambda (store args)
                 (declare (ignorable store args))
                 (let ,(loop for var in vars
                             collect `(,var (getf args ,(intern (symbol-name var) :keyword))))
                   (declare (ignorable ,@vars))
                   ,@body))))))

(defun pick (args &rest keys)
  "The pairs of ARGS whose key is one of KEYS: the keyword arguments given."
  (loop for (k v) on args by #'cddr
        when (member k keys) nconc (list k v)))

;;; Argument types

(defun natural-p (x) (typep x '(integer 0)))
(defun positive-p (x) (typep x '(integer 1)))

(defun refuse (op format &rest arguments)
  (error 'bad-arguments :op (op-name op) :message (apply #'format nil format arguments)))

(defun decode-argument (op name type value)
  "VALUE (JSON data) of argument NAME as TYPE wants it, else BAD-ARGUMENTS."
  (flet ((bad (what)
           (refuse op "argument ~A must be ~A, not ~A" name what (json-protocol:encode value)))
         (one-of (choices)
           (or (enum-value value choices)
               (refuse op "argument ~A must be one of ~{~(~A~)~^, ~}, not ~A"
                       name choices (json-protocol:encode value)))))
    (ecase type
      (:string (if (stringp value) value (bad "a string")))
      (:natural (if (natural-p value) value (bad "a natural number")))
      (:positive (if (positive-p value) value (bad "a positive integer")))
      (:boolean (if (member value '(t nil)) value (bad "true or false")))
      (:naturals (if (and (vectorp value) (not (stringp value)) (every #'natural-p value))
                     (coerce value 'list)
                     (bad "an array of natural numbers")))
      (:strings (if (and (vectorp value) (not (stringp value)) (every #'stringp value))
                    (coerce value 'list)
                    (bad "an array of strings")))
      (:limit (if (typep value '(integer 1 20)) value (bad "an integer from 1 to 20")))
      (:object (if (hash-table-p value) (json-plist value) (bad "an object")))
      (:version (if (collab-protocol:version-string-p value)
                    value
                    (bad "a version string such as 1.2.0")))
      (:state (one-of '(:working :idle :paused)))
      (:kind (one-of '(:notice :question :answer :warning)))
      (:outcome (one-of '(:pass :fail)))
      (:task-state (one-of '(:open :bidding :taken :done)))
      (:topic (or (topic-value value)
                  (bad "a topic: everyone, repo:NAME, lane:NAME or host:ID")))
      (:topics (if (and (vectorp value) (not (stringp value)) (every #'topic-value value))
                   (map 'list #'topic-value value)
                   (bad "an array of topics: everyone, repo:NAME, lane:NAME or host:ID")))
      (:timeout (if (typep value '(real 0 300)) value (bad "a number of seconds from 0 to 300")))
      (:amount (if (typep value '(real 0)) value (bad "a number from 0")))
      (:fit (if (typep value '(integer 0 100)) value (bad "an integer from 0 to 100")))
      (:criteria (let ((by (and (vectorp value)
                                (map 'list (lambda (name)
                                             (and (stringp name) (enum-value name '(:fit :cost :ready))))
                                     value))))
                   (if (and by (notany #'null by) (equal by (remove-duplicates by)))
                       by
                       (bad "an array of fit, cost and ready, each at most once")))))))

(defun decode-arguments (op arguments)
  "The plist of OP's given ARGUMENTS (a JSON object or NIL), decoded. Refuses a
name OP does not take, a missing required one and a bad value. JSON null is
not given."
  (let ((specs (op-arguments op)))
    (when arguments
      (let ((unknown (sort (loop for k being the hash-keys of arguments
                                 unless (or (equal k "op") (assoc k specs :test #'equal))
                                   collect k)
                           #'string<)))
        (when unknown
          (refuse op "unknown argument~P ~{~A~^, ~}; ~A takes ~:[none~;~:*~{~A~^, ~}~]"
                  (length unknown) unknown (op-name op) (mapcar #'first specs)))))
    (loop for (name key type required) in specs
          for (value present) = (multiple-value-list
                                 (if arguments (gethash name arguments) (values nil nil)))
          for given = (and present (not (eq value :null)))
          when (and required (not given))
            do (refuse op "missing required argument ~A" name)
          when given
            nconc (list key (decode-argument op name type value)))))

(defun run-op (store arguments)
  "Run the op ARGUMENTS name on STORE. → the result data. Signals UNKNOWN-OP,
BAD-ARGUMENTS or a collab-protocol error. Arguments are checked before the
body runs (a version string with VERSION-STRING-P), so any other error from
the body is a bug and is not mapped to BAD-ARGUMENTS."
  (let* ((name (if arguments (gethash "op" arguments :null) :null))
         (op (find-op name)))
    (unless op
      (error 'unknown-op :op (if (or (stringp name) (realp name)) name :null)))
    (funcall (op-function op) store (decode-arguments op arguments))))

;;; The ops, in catalog order. Each body is one protocol call plus encoding.

(define-op "ops" ()
  (obj "ops" (ops-json)))

(define-op "hello" ((host :string :required) (os :string) (arch :string) (offers :object))
  (let ((h (apply #'collab-protocol:register-host store host (pick args :os :arch :offers))))
    (obj "host" (host-json h)
         "principal" (nullable rpc-protocol:*rpc-principal*)
         "cursor" (collab-protocol:board-cursor store)
         "server" *server-name*
         "version" *server-version*
         "ops" (ops-json))))

(define-op "announce" ((lane :string :required) (host :string :required)
                       (repo :string) (path :string) (item :string) (branch :string)
                       (pids :naturals) (state :state) (ttl :positive))
  (let* ((shared '())
         (a (handler-bind ((collab-protocol:checkout-shared
                             (lambda (c)
                               (setf shared (collab-protocol:checkout-shared-holders c))
                               (muffle-warning c))))
              (apply #'collab-protocol:announce store lane host
                     (pick args :repo :path :item :branch :pids :state :ttl)))))
    (obj "announcement" (announcement-json a)
         "sharedWith" (coerce shared 'vector))))

(define-op "heartbeat" ((lane :string :required) (item :string) (state :state) (pids :naturals))
  ;; item given: that record; else every record of the lane
  (obj "announcements"
       (json-list #'announcement-json
                  (apply #'collab-protocol:heartbeat store lane (pick args :item :state :pids)))))

(define-op "release" ((lane :string :required) (item :string))
  ;; item given: that record; else every record of the lane
  (obj "released" (and (apply #'collab-protocol:release-lane store lane (pick args :item)) t)))

(define-op "list" ((host :string) (repo :string))
  (obj "announcements"
       (json-list #'announcement-json
                  (apply #'collab-protocol:list-announcements store (pick args :host :repo)))))

(define-op "who" ((host :string) (pid :natural) (path :string) (repo :string))
  (obj "announcements"
       (json-list #'announcement-json
                  (apply #'collab-protocol:who store (pick args :host :pid :path :repo)))))

(define-op "reserve" ((repo :string :required) (version :version :required)
                      (lane :string :required) (ttl :positive) (next :boolean))
  (obj "reservation"
       (reservation-json
        (handler-bind ((collab-protocol:version-unavailable
                         (lambda (c)
                           ;; next: true answers the refusal with the protocol's restart
                           (when next (collab-protocol:take-next-version c)))))
          (apply #'collab-protocol:reserve-version store repo version lane
                 (pick args :ttl))))))

(define-op "release-version" ((repo :string :required) (version :version :required)
                              (lane :string :required))
  (obj "released" (and (collab-protocol:release-version store repo version lane) t)))

(define-op "delete-reservation" ((repo :string :required) (version :version :required))
  ;; whoever holds it; a published version stays published
  (obj "deleted" (and (collab-protocol:delete-reservation store repo version) t)))

(define-op "published" ((repo :string :required) (version :version :required)
                        (lane :string) (host :string))
  (obj "message"
       (message-json
        (apply #'collab-protocol:mark-published store repo version (pick args :lane :host)))))

(define-op "repo-created" ((repo :string :required) (lane :string) (host :string))
  (obj "message"
       (message-json
        (apply #'collab-protocol:mark-repo-created store repo (pick args :lane :host)))))

(define-op "post" ((topic :topic) (text :string :required) (kind :kind)
                   (author :string) (host :string) (data :object)
                   (reply-to :positive) (key :string) (ttl :positive))
  ;; a reply goes to the author of the message, and answers it when it is a question
  (let* ((original (and reply-to
                        (or (collab-protocol:find-message store reply-to)
                            (error 'collab-protocol:message-not-found :cursor reply-to))))
         (kind (or kind
                   (if (and original (eq :question (collab-protocol:message-kind original)))
                       :answer
                       :notice)))
         (topic (or topic
                    (and original
                         (if (collab-protocol:message-author original)
                             (list :lane (collab-protocol:message-author original))
                             (collab-protocol:message-topic original))))))
    (unless topic
      (refuse (find-op "post") "missing argument topic (only a reply can do without it)"))
    (when (and (eq kind :answer) (null reply-to))
      (refuse (find-op "post") "an answer needs reply-to, the cursor of the question"))
    (obj "message"
         (message-json
          (apply #'collab-protocol:post-message store topic kind text
                 :ttl (or ttl (and (eq kind :warning) +warning-ttl+))
                 (pick args :author :host :data :reply-to :key))))))

(defun messages-json (messages cursor)
  (obj "messages" (json-list #'message-json messages) "cursor" cursor))

(define-op "read" ((after :natural) (topics :topics) (limit :positive))
  (multiple-value-call #'messages-json
                       (apply #'collab-protocol:read-messages store (pick args :after :topics :limit))))

(define-op "wait" ((after :natural) (topics :topics) (limit :positive) (timeout :timeout))
  (multiple-value-call #'messages-json
                       (apply #'collab-protocol:wait-messages store
                              :timeout (or timeout 30) (pick args :after :topics :limit))))

(define-op "inbox" ((lane :string :required) (host :string :required) (repos :strings)
                    (limit :limit) (peek :boolean) (json :boolean))
  (let ((inbox (apply #'collab-protocol:read-inbox store lane host
                      (pick args :repos :limit :peek))))
    (if json
        (inbox-json inbox)
        (inbox-text inbox lane host (collab-protocol:store-now store)))))

(define-op "message" ((cursor :positive :required))
  (let ((message (or (collab-protocol:find-message store cursor)
                     (error 'collab-protocol:message-not-found :cursor cursor))))
    (message-text message (collab-protocol:message-readings store cursor)
                  (collab-protocol:store-now store))))

(define-op "unread" ((host :string :required))
  (unread-text store host (collab-protocol:store-now store)))

(define-op "delete-message" ((cursor :positive :required))
  ;; cursors are never reused: the board cursor stays
  (obj "deleted" (and (collab-protocol:delete-message store cursor) t)))

(define-op "task-post" ((what :string :required) (asker :string :required)
                        (host :string) (item :string) (needs :object) (data :object))
  (obj "task"
       (task-json
        (apply #'collab-protocol:post-task store what asker
               (pick args :host :item :needs :data)))))

(define-op "task-take" ((lane :string :required) (host :string) (offers :object)
                        (id :positive) (next :boolean))
  (let ((task (handler-bind ((collab-protocol:task-already-taken
                               (lambda (c)
                                 (when next (collab-protocol:take-next-task c)))))
                (apply #'collab-protocol:take-task store lane (pick args :host :offers :id)))))
    (obj "task" (if task (task-json task) :null))))

(define-op "task-result" ((id :positive :required) (lane :string :required)
                          (outcome :outcome :required) (log :string) (ref :string))
  (obj "task"
       (task-json
        (apply #'collab-protocol:report-result store id lane outcome (pick args :log :ref)))))

(define-op "task-release" ((id :positive :required) (lane :string :required))
  (obj "task" (task-json (collab-protocol:release-task store id lane))))

(define-op "task-list" ((state :task-state) (asker :string) (taker :string))
  (obj "tasks"
       (json-list #'task-json
                  (apply #'collab-protocol:list-tasks store (pick args :state :asker :taker)))))

(define-op "task-call" ((what :string :required) (asker :string :required)
                        (host :string) (item :string) (needs :object) (data :object)
                        (by :criteria) (within :amount))
  (obj "task"
       (task-json
        (apply #'collab-protocol:call-for-bids store what asker
               (pick args :host :item :needs :data :by :within)))))

(define-op "task-bid" ((id :positive :required) (lane :string :required)
                       (host :string) (offers :object)
                       (fit :fit) (cost :amount) (within :amount))
  (obj "task"
       (task-json
        (apply #'collab-protocol:place-bid store id lane
               (pick args :host :offers :fit :cost :within)))))

(define-op "task-unbid" ((id :positive :required) (lane :string :required))
  (obj "withdrawn" (collab-protocol:withdraw-bid store id lane)))

(define-op "task-award" ((id :positive :required) (lane :string :required))
  ;; lane asks; the rule of the protocol decides who gets it
  (let ((task (collab-protocol:award-task store id lane)))
    (obj "task" (if task (task-json task) :null))))

(define-op "task-why" ((id :positive :required) (lane :string :required)
                       (host :string) (offers :object))
  (why-json (apply #'collab-protocol:explain-task store id lane (pick args :host :offers))))

(define-op "delete-task" ((id :positive :required))
  ;; any state; ids are never reused
  (obj "deleted" (and (collab-protocol:delete-task store id) t)))

(define-op "gap" ((host :string :required))
  ;; may HOST's server restart now? Only reports; restarts nothing
  (let* ((records (collab-protocol:list-announcements store :host host))
         (busy (remove-duplicates
                (loop for a in records
                      unless (eq (collab-protocol:announcement-state a) :idle)
                        collect (collab-protocol:announcement-lane a))
                :test #'equal)))
    (obj "host" host
         "idle" (null busy)
         "lanes" (json-list (lambda (a)
                              (obj "lane" (collab-protocol:announcement-lane a)
                                   "item" (nullable (collab-protocol:announcement-item a))
                                   "state" (enum-json (collab-protocol:announcement-state a))))
                            records)
         "busy" (coerce busy 'vector))))
