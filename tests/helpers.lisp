(in-package #:collab-mcp/tests)

;;; The store clock is driven by hand: no test sleeps for expiry.

(defvar *now* 1000)

(defvar *executed* nil
  "Set by a task's text if anything ever evaluated it.")

(defun make-store (&key (lease 300))
  (collab-protocol:make-memory-store :clock (lambda () *now*) :lease lease))

(defun obj (&rest kvs)
  "A JSON object: an EQUAL hash table with string keys."
  (apply #'mcp-protocol:json-object kvs))

(defun connect-in-process (server)
  "An initialized MCP client of SERVER over the in-process transport."
  (let* ((transport (rpc-backend-inprocess:make-inprocess-rpc-transport))
         (client (make-instance 'mcp-protocol:mcp-client
                                :transport transport :era :unknown
                                :name "collab-mcp-test" :version "0")))
    (mcp-protocol:serve-mcp server :transport transport)
    (mcp-protocol:mcp-initialize client)
    client))

(defvar *client* nil)
(defvar *store* nil)

(defmacro with-collab ((&key (store '(make-store))) &body body)
  "BODY with *STORE* a fresh store and *CLIENT* an MCP client of a collab
server on it, in-process."
  `(let* ((*now* 1000)
          (*store* ,store)
          (*client* (connect-in-process (collab-mcp:make-collab-server *store*))))
     ,@body))

(defun collab (op &rest kvs)
  "Call the collab tool with OP and the argument pairs KVS (string keys).
→ (values structuredContent isError text)."
  (let* ((args (apply #'obj (if op (list* "op" op kvs) kvs)))
         (result (mcp-protocol:call-tool *client* "collab" args))
         (content (gethash "content" result))
         (text (and (plusp (length content))
                    (gethash "text" (aref content 0)))))
    (values (gethash "structuredContent" result)
            (gethash "isError" result)
            text)))

(defun ok-call (op &rest kvs)
  "As COLLAB, for a call that must succeed: → structuredContent."
  (multiple-value-bind (data error text) (apply #'collab op kvs)
    (when error
      (error "collab ~a failed: ~a" op text))
    data))

(defun jget (value &rest keys)
  "Walk VALUE by KEYS: a string is an object member, an integer an array index."
  (dolist (k keys value)
    (setf value (etypecase k
                  (string (and (hash-table-p value) (gethash k value)))
                  (integer (and (vectorp value) (< k (length value)) (aref value k)))))))

(defun keys-of (object)
  "The member names of OBJECT, sorted."
  (sort (loop for k being the hash-keys of object collect k) #'string<))

(defun field-of (key objects)
  "KEY of each object in the vector OBJECTS, as a list."
  (map 'list (lambda (o) (gethash key o)) objects))

(defun all-ops ()
  '("ops" "hello" "announce" "heartbeat" "release" "list" "who"
    "reserve" "release-version" "delete-reservation" "published" "repo-created"
    "post" "read" "wait" "inbox" "message" "unread" "delete-message"
    "task-post" "task-take" "task-result" "task-release" "task-list" "task-call" "task-bid" "task-unbid" "task-award" "task-why" "delete-task"
    "gap"))

(defun names-every-op-p (text)
  (every (lambda (op) (search op text)) (all-ops)))

(defun tool-error-p (expected-error op &rest kvs)
  "True when the call answers a tool error (isError, not an RPC error) whose
structuredContent error is EXPECTED-ERROR."
  (multiple-value-bind (data error) (apply #'collab op kvs)
    (and (eq error t)
         (hash-table-p data)
         (equal (gethash "error" data) expected-error))))

(defun temp-dir (name)
  "A fresh empty directory under the system temp directory."
  (let ((dir (uiop:ensure-directory-pathname
              (merge-pathnames (format nil "collab-mcp-test-~a-~d/" name (random 1000000000))
                               (uiop:temporary-directory)))))
    (uiop:delete-directory-tree dir :validate t :if-does-not-exist :ignore)
    (ensure-directories-exist dir)
    dir))

(defmacro with-temp-dir ((var name) &body body)
  `(let ((,var (temp-dir ,name)))
     (unwind-protect (progn ,@body)
       (uiop:delete-directory-tree ,var :validate t :if-does-not-exist :ignore))))
