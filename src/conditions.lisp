(in-package #:collab-mcp)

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

(define-condition usage-error (collab-mcp-error)
  ((reason :initarg :reason :reader usage-error-reason))
  (:report (lambda (c s) (format s "~A" (usage-error-reason c))))
  (:documentation "The command line is not one MAIN understands."))
