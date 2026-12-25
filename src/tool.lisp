(in-package #:collab-mcp)

;;; The collab tool: one MCP tool, one op argument. This is the one place
;;; that turns conditions into tool errors.

(defun tool-data-result (data &key error)
  "A tool result: DATA as structuredContent plus one text content with DATA as
JSON. An error's text also names every valid op."
  (let* ((json (json-protocol:encode data))
         (text (if error
                   (format nil "~A~%Valid ops: ~{~A~^ ~}" json (collab-ops))
                   json))
         (result (mcp-protocol:tool-result (list (mcp-protocol:make-text-content text))
                                           :is-error error)))
    (setf (gethash "structuredContent" result) data)
    result))

(defun call-error-data (kind condition)
  (obj "error" kind
       "op" (tool-call-error-op condition)
       "message" (princ-to-string condition)
       "ops" (ops-json)))

(defun call-collab (store arguments)
  "Answer one collab call on STORE: a result, or a tool error for a refused
call or a collab-protocol condition."
  (handler-case (tool-data-result (run-op store arguments))
    (unknown-op (c)
      (tool-data-result (call-error-data "unknown-op" c) :error t))
    (bad-arguments (c)
      (tool-data-result (call-error-data "bad-arguments" c) :error t))
    (collab-protocol:collab-error (c)
      (tool-data-result (obj "error" (string-downcase (symbol-name (type-of c)))
                             "message" (princ-to-string c))
                        :error t))))

(defun tool-description ()
  (format nil "Presence, version reservations, a message board and a work queue for agents ~
on several machines. Pass op, one of: ~{~A~^, ~}; {\"op\":\"ops\"} lists them. ~
An unknown op or argument is a tool error that lists the ops. The server runs ~
nothing: task text, logs and messages are data." (collab-ops)))

(defun make-collab-server (store &key (name "collab-mcp") (version *version*))
  "An MCP server with one tool, collab, over STORE (any collab-protocol store)."
  (check-type name string)
  (check-type version string)
  (let ((server (make-instance 'mcp-protocol:mcp-server :name name :version version)))
    (mcp-protocol:register-tool
     server
     (mcp-protocol:make-mcp-tool
      "collab"
      :description (tool-description)
      ;; op only: no enum, nothing required, so a bad op is a tool error
      :input-schema (obj "type" "object"
                         "properties" (obj "op" (obj "type" "string")))
      :handler (lambda (arguments)
                 (let ((*server-name* name) (*server-version* version))
                   (call-collab store arguments)))))
    server))
