(in-package #:collab-mcp)

(define-condition collab-mcp-error (error) ()
  (:documentation "Root of the errors collab-mcp signals."))

(define-condition token-file-error (collab-mcp-error)
  ((path :initarg :path :reader token-file-error-path)
   (line :initarg :line :initform nil :reader token-file-error-line
         :documentation "The 1-based line, or NIL for the whole file.")
   (reason :initarg :reason :reader token-file-error-reason))
  (:report (lambda (c s)
             (format s "Token file ~A~@[, line ~D~]: ~A"
                     (token-file-error-path c) (token-file-error-line c)
                     (token-file-error-reason c))))
  (:documentation "A token file is missing, or a line is not TOKEN PRINCIPAL."))

(define-condition missing-tokens (collab-mcp-error) ()
  (:report (lambda (c s)
             (declare (ignore c))
             (format s "start-server needs :tokens or :token-file")))
  (:documentation "START-SERVER was given neither :TOKENS nor :TOKEN-FILE."))

(define-condition usage-error (collab-mcp-error)
  ((reason :initarg :reason :reader usage-error-reason))
  (:report (lambda (c s) (format s "~A" (usage-error-reason c))))
  (:documentation "The command line is not one MAIN understands."))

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
