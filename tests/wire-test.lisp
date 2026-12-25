(in-package #:collab-mcp/tests)

;;; collab-mcp#8: object member names from callers are not interned.

(defun fresh-key ()
  (format nil "k~36r~36r" (random (expt 36 8)) (get-universal-time)))

(deftest unknown-keys-are-not-interned
  (with-collab ()
    (let* ((key (fresh-key))
           (hello (ok-call "hello" "host" "mac"
                           "offers" (obj "os" "macos" "OS" "shout" key 1
                                         "nested" (obj (fresh-key) "x")))))
      (ok (null (find-symbol (string-upcase key) :keyword)) "no keyword for a caller's name")
      (testing "every member comes back, case kept"
        (ok (equal "macos" (jget hello "host" "offers" "os")))
        (ok (equal "shout" (jget hello "host" "offers" "OS")) "os and OS stay apart")
        (ok (equal 1 (jget hello "host" "offers" key)))
        (ok (= 1 (hash-table-count (jget hello "host" "offers" "nested")))))
      (testing "a known name is a keyword for the store"
        (ok (equal "macos" (getf (collab-protocol:host-offers
                                  (collab-protocol:find-host *store* "mac"))
                                 :os)))))))

(deftest known-keys-still-match-needs
  (with-collab ()
    (ok-call "hello" "host" "win" "offers" (obj "os" "windows" "Gadget" "y"))
    (ok-call "task-post" "what" "build" "asker" "a" "needs" (obj "os" "windows")
             "data" (obj "Mixed" #(1 2) "repo" "r"))
    (let ((task (jget (ok-call "task-take" "lane" "l" "host" "win") "task")))
      (ok (hash-table-p task) "needs on a known key fit the host's offers")
      (ok (equalp #(1 2) (jget task "data" "Mixed")))
      (ok (equal "r" (jget task "data" "repo"))))))

(deftest arrays-of-strings-stay-arrays
  (with-collab ()
    (ok-call "task-post" "what" "w" "asker" "a" "data" (obj "x" #("a" "b")))
    (let ((task (jget (ok-call "task-take" "lane" "l" "host" "h") "task")))
      (ok (equalp #("a" "b") (jget task "data" "x"))))))
