(in-package #:collab-mcp/tests)

;;; collab-mcp#30: a task that asks for bids, over the wire.

(defun bid-of (lane task)
  (find lane (jget task "bids") :key (lambda (bid) (jget bid "lane")) :test #'equal))

(deftest task-call-bid-award
  (with-collab ()
    (ok-call "hello" "host" "mac" "os" "macos" "offers" (obj "os" "macos" "cores" 10))
    (let ((task (jget (ok-call "task-call" "what" "Render it." "asker" "fix-1" "host" "mac"
                               "needs" (obj "cores" (obj "at-least" 8)) "by" (vector "cost" "ready")
                               "within" 60)
                      "task")))
      (ok (equal '("asker" "askerHost" "bids" "by" "data" "id" "item" "log" "needs" "outcome"
                   "postedAt" "ref" "state" "taker" "takerHost" "until" "what")
                 (keys-of task)))
      (ok (equal "bidding" (jget task "state")))
      (ok (equalp #("cost" "ready") (jget task "by")))
      (ok (equal 1060 (jget task "until")))
      (ok (equal 8 (jget task "needs" "cores" "at-least")) "the needs come back as they went in"))
    (testing "not for the first taker"
      (ok (eq :null (jget (ok-call "task-take" "lane" "w" "host" "mac") "task")))
      (ok (tool-error-p "task-wants-bids" "task-take" "lane" "w" "id" 1))
      (ok (eq :null (jget (ok-call "task-take" "lane" "w" "id" 1 "next" t) "task"))))
    (ok-call "task-bid" "id" 1 "lane" "m1" "host" "mac" "cost" 2.5d0 "within" 30 "fit" 90)
    (ok-call "task-bid" "id" 1 "lane" "small" "offers" (obj "cores" 2) "cost" 0)
    (let* ((task (jget (ok-call "task-bid" "id" 1 "lane" "m2" "host" "mac" "cost" 2) "task"))
           (bid (bid-of "m1" task)))
      (ok (equal '("cost" "fit" "host" "lane" "offers" "readyAt" "time") (keys-of bid)))
      (ok (equal '(2.5d0 90 1030 1000 10)
                 (list (jget bid "cost") (jget bid "fit") (jget bid "readyAt") (jget bid "time")
                       (jget bid "offers" "cores"))))
      (ok (eq :null (jget (bid-of "m2" task) "fit"))))
    (testing "only the asker before the deadline"
      (ok (tool-error-p "bids-open" "task-award" "id" 1 "lane" "m1")))
    (ok (equal '(1) (field-of "id" (jget (ok-call "task-list" "state" "bidding") "tasks"))))
    (let ((task (jget (ok-call "task-award" "id" 1 "lane" "fix-1") "task")))
      (ok (equal '("taken" "m2" "mac")
                 (list (jget task "state") (jget task "taker") (jget task "takerHost")))))
    (testing "why"
      (let ((why (ok-call "task-why" "id" 1 "lane" "m1")))
        (ok (equal '("bid" "lostTo" "on" "state" "taker" "task" "unmet") (keys-of why)))
        (ok (equal '(t "m2" "cost") (list (jget why "bid") (jget why "lostTo") (jget why "on")))))
      (let ((unmet (jget (ok-call "task-why" "id" 1 "lane" "small") "unmet" 0)))
        (ok (equal '("cores" 8 2) (list (jget unmet "key") (jget unmet "need" "at-least")
                                        (jget unmet "offered")))))
      (let ((why (ok-call "task-why" "id" 1 "lane" "new")))
        (ok (null (jget why "bid")))
        (ok (eq :null (jget why "unmet" 0 "offered")))))
    (testing "the winner gives it back"
      (ok (equal "bidding" (jget (ok-call "task-release" "id" 1 "lane" "m2") "task" "state"))))
    (ok (eq t (jget (ok-call "task-unbid" "id" 1 "lane" "m1") "withdrawn")))
    (ok (null (jget (ok-call "task-unbid" "id" 1 "lane" "m1") "withdrawn")))
    (ok (eq :null (jget (ok-call "task-award" "id" 1 "lane" "fix-1") "task")) "no bid that fits")))

(deftest bad-bids-are-refused-with-the-argument
  (with-collab ()
    (ok-call "task-call" "what" "x" "asker" "a")
    (ok-call "task-post" "what" "y" "asker" "a")
    (dolist (by (list (vector) (vector "beauty") (vector "cost" "cost") "cost" (vector 1)))
      (ok (tool-error-p "bad-arguments" "task-call" "what" "x" "asker" "a" "by" by)))
    (ok (tool-error-p "bad-arguments" "task-call" "what" "x" "asker" "a" "within" -1))
    (ok (tool-error-p "bad-arguments" "task-bid" "id" 1 "lane" "l" "cost" "cheap"))
    (ok (tool-error-p "bad-arguments" "task-bid" "id" 1 "lane" "l" "fit" 101))
    (ok (tool-error-p "bad-arguments" "task-bid" "id" 1))
    (ok (tool-error-p "task-takes-no-bids" "task-bid" "id" 2 "lane" "l"))
    (ok (tool-error-p "task-not-found" "task-award" "id" 9 "lane" "l"))
    (ok (= 2 (length (jget (ok-call "task-list") "tasks"))))))
