(in-package #:collab-mcp/tool)

(define-condition collab-mcp-error (error) ()
  (:documentation "Root of the errors collab-mcp signals."))

(define-condition tool-call-error (collab-mcp-error)
  ((op :initarg :op :initform :null :reader tool-call-error-op
       :documentation "The op as the caller sent it (JSON data), or :NULL."))
  (:documentation "A collab call refused before any store call."))

(define-condition unknown-op (tool-call-error) ()
  (:report (lambda (c s)
             (let ((op (tool-call-error-op c)))
               (if (eq op :null)
                   (format s "No op given; give one of: ~{~A~^ ~}" (collab-ops))
                   (format s "Unknown op ~S; give one of: ~{~A~^ ~}" op (collab-ops)))))))

(define-condition bad-arguments (tool-call-error)
  ((message :initarg :message :reader bad-arguments-message))
  (:report (lambda (c s)
             (format s "op ~A: ~A" (tool-call-error-op c) (bad-arguments-message c)))))
