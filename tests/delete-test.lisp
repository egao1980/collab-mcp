(in-package #:collab-mcp/tests)

;;; delete-reservation, delete-message, delete-task: {"deleted":bool}

(deftest delete-reservation-op
  (with-collab ()
    (ok-call "announce" "lane" "a" "host" "mac")
    (ok-call "reserve" "repo" "json-protocol" "version" "0.5.0" "lane" "a")
    (testing "a live reservation goes, whoever holds it"
      (let ((data (ok-call "delete-reservation" "repo" "json-protocol" "version" "0.5.0")))
        (ok (equal '("deleted") (keys-of data)))
        (ok (eq t (jget data "deleted")))))
    (testing "gone: false, and another lane may reserve it"
      (ok (eq nil (jget (ok-call "delete-reservation" "repo" "json-protocol" "version" "0.5.0")
                        "deleted")))
      (ok (equal "b" (jget (ok-call "reserve" "repo" "json-protocol" "version" "0.5.0" "lane" "b")
                           "reservation" "lane"))))
    (testing "a published version stays published"
      (ok-call "published" "repo" "json-protocol" "version" "0.5.0" "lane" "b")
      (ok (eq nil (jget (ok-call "delete-reservation" "repo" "json-protocol" "version" "0.5.0")
                        "deleted")))
      (ok (tool-error-p "version-published" "reserve" "repo" "json-protocol" "version" "0.5.0"
                        "lane" "c")))
    (testing "arguments"
      (ok (tool-error-p "bad-arguments" "delete-reservation" "repo" "json-protocol"))
      (ok (tool-error-p "bad-arguments" "delete-reservation" "repo" "json-protocol"
                        "version" "five"))
      (ok (tool-error-p "bad-arguments" "delete-reservation" "repo" "json-protocol"
                        "version" "0.6.0" "lane" "a")))))

(deftest delete-message-op
  (with-collab ()
    (ok-call "post" "topic" "everyone" "text" "one")
    (ok-call "post" "topic" "everyone" "text" "two")
    (testing "a message on the board goes"
      (let ((data (ok-call "delete-message" "cursor" 1)))
        (ok (equal '("deleted") (keys-of data)))
        (ok (eq t (jget data "deleted"))))
      (ok (equal '(2) (field-of "cursor" (jget (ok-call "read") "messages")))))
    (testing "gone or never there: false"
      (ok (eq nil (jget (ok-call "delete-message" "cursor" 1) "deleted")))
      (ok (eq nil (jget (ok-call "delete-message" "cursor" 99) "deleted"))))
    (testing "cursors are not reused"
      (ok (equal 2 (jget (ok-call "hello" "host" "mac") "cursor")))
      (ok (equal 3 (jget (ok-call "post" "topic" "everyone" "text" "three") "message" "cursor"))))
    (testing "arguments"
      (ok (tool-error-p "bad-arguments" "delete-message"))
      (ok (tool-error-p "bad-arguments" "delete-message" "cursor" 0))
      (ok (tool-error-p "bad-arguments" "delete-message" "cursor" "1")))))

(deftest delete-task-op
  (with-collab ()
    (ok-call "task-post" "what" "one" "asker" "a")
    (ok-call "task-post" "what" "two" "asker" "a")
    (ok-call "task-take" "lane" "t" "id" 2)
    (testing "a task goes in any state"
      (let ((data (ok-call "delete-task" "id" 2)))
        (ok (equal '("deleted") (keys-of data)))
        (ok (eq t (jget data "deleted"))))
      (ok (eq t (jget (ok-call "delete-task" "id" 1) "deleted")))
      (ok (equalp #() (jget (ok-call "task-list") "tasks"))))
    (testing "gone: false; ids are not reused"
      (ok (eq nil (jget (ok-call "delete-task" "id" 2) "deleted")))
      (ok (equal 3 (jget (ok-call "task-post" "what" "three" "asker" "a") "task" "id"))))
    (testing "arguments"
      (ok (tool-error-p "bad-arguments" "delete-task"))
      (ok (tool-error-p "bad-arguments" "delete-task" "id" 0))
      (ok (tool-error-p "bad-arguments" "delete-task" "id" 1 "lane" "t")))))
