(in-package #:collab-mcp)

;;; Token files: one TOKEN PRINCIPAL pair per line; blank lines and # lines
;;; are skipped. Kept 0600.

(defun random-hex (octets)
  "OCTETS CSPRNG octets (crypto-protocol, OpenSSL's RAND_bytes) as lower-case hex."
  (encoding-protocol:encode-base16 (crypto-protocol:generate-key :nbytes octets)
                                   :case :lower))

(defun blank-char-p (c)
  (member c '(#\Space #\Tab #\Return)))

(defun line-fields (line)
  "The words of LINE, split on spaces and tabs."
  (loop with start = 0 and fields = '()
        for end = (position-if #'blank-char-p line :start start)
        do (when (< start (or end (length line)))
             (push (subseq line start end) fields))
           (if end (setf start (1+ end)) (return (nreverse fields)))))

(defun read-token-file (path)
  "The (token . principal) pairs of the token file PATH, in file order.
A missing file, a line with other than two fields, or no token at all:
TOKEN-FILE-ERROR."
  (unless (probe-file path)
    (error 'token-file-error :path path :reason "no such file"))
  (let ((pairs '()))
    (with-open-file (in path :external-format :utf-8)
      (loop for line = (read-line in nil)
            for n from 1
            while line
            do (let ((fields (line-fields line)))
                 (cond ((null fields))
                       ((char= #\# (char (first fields) 0)))
                       ((= 2 (length fields))
                        (push (cons (first fields) (second fields)) pairs))
                       (t (error 'token-file-error
                                 :path path :line n
                                 :reason (format nil "~D field~:P, want TOKEN PRINCIPAL"
                                                 (length fields))))))))
    (unless pairs
      (error 'token-file-error :path path :reason "no token"))
    (nreverse pairs)))

(defun ensure-token-file (path)
  "As READ-TOKEN-FILE. A missing file is first made, with its directories,
mode 0600, holding one new token (32 CSPRNG octets as hex) for principal
local. An existing file is read and left alone."
  (unless (probe-file path)
    (ensure-directories-exist path)
    (stack-pathlib:write-bytes
     path (encoding-protocol:encode-utf-8 (format nil "~A local~%" (random-hex 32)))
     :mode #o600))
  (read-token-file path))
