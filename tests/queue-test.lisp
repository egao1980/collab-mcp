(in-package #:collab-mcp/tests)

(deftest task-post-take-result
  (with-collab ()
    (ok-call "hello" "host" "win" "os" "windows" "offers" (obj "os" "windows"))
    (ok-call "hello" "host" "mac" "os" "macos" "offers" (obj "os" "macos"))
    (let ((task (jget (ok-call "task-post" "what" "Run the suite on Windows." "asker" "fix-1"
                               "host" "mac" "item" "json-protocol#4"
                               "needs" (obj "os" "windows") "data" (obj "branch" "agent/fix-1"))
                      "task")))
      (ok (equal '("asker" "askerHost" "data" "id" "item" "log" "needs" "outcome" "postedAt"
                   "ref" "state" "taker" "takerHost" "what")
                 (keys-of task)))
      (ok (equal 1 (jget task "id")))
      (ok (equal "open" (jget task "state")))
      (ok (equal "fix-1" (jget task "asker")))
      (ok (equal "mac" (jget task "askerHost")))
      (ok (equal "windows" (jget task "needs" "os")))
      (ok (equal "agent/fix-1" (jget task "data" "branch")))
      (ok (eq :null (jget task "taker")))
      (ok (eq :null (jget task "outcome")))
      (ok (equal 1000 (jget task "postedAt"))))
    (testing "a mac lane gets nothing: needs do not fit its host's offers"
      (ok (eq :null (jget (ok-call "task-take" "lane" "m1" "host" "mac") "task"))))
    (testing "explicit offers override the host's"
      (ok (eq :null (jget (ok-call "task-take" "lane" "w0" "host" "win" "offers" (obj "os" "linux"))
                          "task"))))
    (let ((task (jget (ok-call "task-take" "lane" "w1" "host" "win") "task")))
      (ok (equal 1 (jget task "id")))
      (ok (equal "taken" (jget task "state")))
      (ok (equal "w1" (jget task "taker")))
      (ok (equal "win" (jget task "takerHost"))))
    (testing "taking it again by id: task-already-taken; next: true takes the next (none)"
      (ok (tool-error-p "task-already-taken" "task-take" "lane" "w2" "host" "win" "id" 1))
      (ok (eq :null (jget (ok-call "task-take" "lane" "w2" "host" "win" "id" 1 "next" t) "task"))))
    (testing "only the taker reports"
      (ok (tool-error-p "task-not-held" "task-result" "id" 1 "lane" "w2" "outcome" "pass")))
    (testing "outcome is pass or fail"
      (ok (tool-error-p "bad-arguments" "task-result" "id" 1 "lane" "w1" "outcome" "maybe")))
    (let ((task (jget (ok-call "task-result" "id" 1 "lane" "w1" "outcome" "fail"
                               "log" "2 of 80 failed" "ref" "agent/fix-1")
                      "task")))
      (ok (equal "done" (jget task "state")))
      (ok (equal "fail" (jget task "outcome")))
      (ok (equal "2 of 80 failed" (jget task "log")))
      (ok (equal "agent/fix-1" (jget task "ref"))))
    (testing "the asker hears about it on its lane topic"
      (let ((m (jget (ok-call "read" "topics" (vector "lane:fix-1")) "messages" 0)))
        (ok (equal "task-done" (jget m "data" "event")))
        (ok (equal 1 (jget m "data" "task")))
        (ok (equal "fail" (jget m "data" "outcome")))))
    (testing "unknown task id"
      (ok (tool-error-p "task-not-found" "task-take" "lane" "w1" "id" 99)))))

(deftest task-release-and-list
  (with-collab ()
    (ok-call "task-post" "what" "one" "asker" "a")
    (ok-call "task-post" "what" "two" "asker" "b")
    (ok-call "task-take" "lane" "t" "id" 2)
    (ok (equal '(1 2) (field-of "id" (jget (ok-call "task-list") "tasks"))))
    (ok (equal '(1) (field-of "id" (jget (ok-call "task-list" "state" "open") "tasks"))))
    (ok (equal '(2) (field-of "id" (jget (ok-call "task-list" "taker" "t") "tasks"))))
    (ok (equal '(1) (field-of "id" (jget (ok-call "task-list" "asker" "a") "tasks"))))
    (ok (tool-error-p "task-not-held" "task-release" "id" 2 "lane" "u"))
    (let ((task (jget (ok-call "task-release" "id" 2 "lane" "t") "task")))
      (ok (equal "open" (jget task "state")))
      (ok (eq :null (jget task "taker"))))
    (ok (tool-error-p "bad-arguments" "task-list" "state" "lost"))))

(deftest the-server-never-executes-a-task
  (with-collab ()
    (setf *executed* nil)
    (let ((what "(setf collab-mcp/tests::*executed* t)"))
      (ok-call "task-post" "what" what "asker" "a" "data" (obj "command" what))
      (ok-call "task-take" "lane" "t")
      (ok-call "task-result" "id" 1 "lane" "t" "outcome" "pass" "log" what)
      (ok (equal what (jget (ok-call "task-list") "tasks" 0 "what")))
      (ok (null *executed*)))))
