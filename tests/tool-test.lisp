(in-package #:collab-mcp/tests)

;;; The tool and its catalog

(deftest one-tool-named-collab
  (with-collab ()
    (let ((tools (mcp-protocol:list-tools *client*)))
      (ok (equal '("collab") (map 'list #'mcp-protocol:mcp-tool-name tools)))
      (testing "the description names every op"
        (ok (names-every-op-p (mcp-protocol:mcp-tool-description (elt tools 0))))))))

(deftest ops-lists-every-op-in-order
  (ok (equal (all-ops) (collab-mcp:collab-ops)))
  (with-collab ()
    (ok (equalp (coerce (all-ops) 'vector) (jget (ok-call "ops") "ops")))))

(deftest unknown-op-is-a-tool-error-listing-the-ops
  (with-collab ()
    (multiple-value-bind (data error text) (collab "frobnicate")
      (ok (eq t error))
      (ok (equal "unknown-op" (jget data "error")))
      (ok (equal "frobnicate" (jget data "op")))
      (ok (equalp (coerce (all-ops) 'vector) (jget data "ops")))
      (ok (names-every-op-p text)))
    (testing "no op at all"
      (multiple-value-bind (data error text) (collab nil)
        (ok (eq t error))
        (ok (equal "unknown-op" (jget data "error")))
        (ok (eq :null (jget data "op")))
        (ok (names-every-op-p text))))
    (testing "an op that is not a string"
      (ok (tool-error-p "unknown-op" 42)))))

(deftest bad-arguments-are-a-tool-error-listing-the-ops
  (with-collab ()
    (testing "a required argument missing"
      (multiple-value-bind (data error text) (collab "announce" "lane" "a")
        (ok (eq t error))
        (ok (equal "bad-arguments" (jget data "error")))
        (ok (equal "announce" (jget data "op")))
        (ok (search "host" (jget data "message")))
        (ok (equalp (coerce (all-ops) 'vector) (jget data "ops")))
        (ok (names-every-op-p text))))
    (testing "a wrong type"
      (ok (tool-error-p "bad-arguments" "announce" "lane" "a" "host" 7))
      (ok (tool-error-p "bad-arguments" "announce" "lane" "a" "host" "m" "ttl" "long"))
      (ok (tool-error-p "bad-arguments" "announce" "lane" "a" "host" "m" "pids" (vector "x"))))
    (testing "a value outside its set"
      (ok (tool-error-p "bad-arguments" "announce" "lane" "a" "host" "m" "state" "asleep"))
      (ok (tool-error-p "bad-arguments" "post" "topic" "nowhere" "text" "x"))
      (ok (tool-error-p "bad-arguments" "reserve" "repo" "r" "version" "one" "lane" "a")))
    (testing "an argument the op does not take"
      (multiple-value-bind (data error) (collab "release" "lane" "a" "lnae" "b")
        (ok (eq t error))
        (ok (equal "bad-arguments" (jget data "error")))
        (ok (search "lnae" (jget data "message")))))
    (testing "nothing was stored by a refused call"
      (ok (equalp #() (jget (ok-call "list") "announcements"))))))

;;; A store whose LIST-TASKS has a bug: a TYPE-ERROR in an op body is ours,
;;; not the caller's, so it must not come back as bad-arguments.
(defclass broken-store (collab-protocol:collab-store) ())

(defmethod collab-protocol:list-tasks ((store broken-store) &key state asker taker)
  (declare (ignore state asker taker))
  (error 'type-error :datum 1 :expected-type 'string))

(deftest a-type-error-in-an-op-is-not-bad-arguments
  (with-collab (:store (make-instance 'broken-store))
    (multiple-value-bind (data error text) (collab "task-list")
      (ok (eq t error))
      (ok (not (equal "bad-arguments" (and (hash-table-p data) (jget data "error")))))
      (ok (search "STRING" text))))
  (testing "a bad version string is still bad-arguments"
    (with-collab ()
      (ok (tool-error-p "bad-arguments" "reserve" "repo" "r" "version" "1.x" "lane" "a")))))

;;; Hosts

(deftest hello-registers-the-host
  (with-collab ()
    (let ((data (ok-call "hello" "host" "mac" "os" "macos" "arch" "arm64"
                         "offers" (obj "os" "macos" "lisp" "sbcl"))))
      (ok (equal '("cursor" "host" "ops" "principal" "server" "version") (keys-of data)))
      (ok (equal "collab-mcp" (jget data "server")))
      (ok (equal (asdf:component-version (asdf:find-system "collab-mcp")) (jget data "version")))
      (ok (equal 0 (jget data "cursor")))
      (ok (eq :null (jget data "principal")) "in-process: no principal")
      (ok (equalp (coerce (all-ops) 'vector) (jget data "ops")))
      (let ((host (jget data "host")))
        (ok (equal '("arch" "id" "lastSeen" "offers" "os") (keys-of host)))
        (ok (equal "mac" (jget host "id")))
        (ok (equal "macos" (jget host "os")))
        (ok (equal "arm64" (jget host "arch")))
        (ok (equal 1000 (jget host "lastSeen")))
        (ok (equal "sbcl" (jget host "offers" "lisp")))))
    (testing "the store has it, as a plist with keyword keys"
      (let ((offers (collab-protocol:host-offers (collab-protocol:find-host *store* "mac"))))
        (ok (= 4 (length offers)))
        (ok (equal "macos" (getf offers :os)))
        (ok (equal "sbcl" (getf offers :lisp)))))
    (testing "no offers: an empty object; no os: null"
      (let ((host (jget (ok-call "hello" "host" "bare") "host")))
        (ok (hash-table-p (jget host "offers")))
        (ok (zerop (hash-table-count (jget host "offers"))))
        (ok (eq :null (jget host "os")))))))

;;; Presence

(deftest announce-heartbeat-release
  (with-collab ()
    (let ((a (jget (ok-call "announce" "lane" "fix-1" "host" "mac" "repo" "json-protocol"
                            "path" "/w/json-protocol" "item" "json-protocol#4"
                            "branch" "agent/fix-1" "pids" (vector 41 42) "ttl" 60)
                   "announcement")))
      (ok (equal '("branch" "expiresAt" "host" "item" "lane" "path" "pids" "repo" "state")
                 (keys-of a)))
      (ok (equal "fix-1" (jget a "lane")))
      (ok (equal "mac" (jget a "host")))
      (ok (equal "json-protocol" (jget a "repo")))
      (ok (equal "/w/json-protocol" (jget a "path")))
      (ok (equal "json-protocol#4" (jget a "item")))
      (ok (equal "agent/fix-1" (jget a "branch")))
      (ok (equalp #(41 42) (jget a "pids")))
      (ok (equal "working" (jget a "state")))
      (ok (equal 1060 (jget a "expiresAt"))))
    (testing "heartbeat moves the expiry and sets the state"
      (setf *now* 1050)
      (let ((a (jget (ok-call "heartbeat" "lane" "fix-1" "state" "idle") "announcements" 0)))
        (ok (equal 1110 (jget a "expiresAt")))
        (ok (equal "idle" (jget a "state")))
        (ok (equalp #(41 42) (jget a "pids")))))
    (testing "list and who"
      (ok-call "announce" "lane" "docs-2" "host" "win" "repo" "cl-stack" "path" "C:/w/cl-stack")
      (ok (equal '("docs-2" "fix-1") (field-of "lane" (jget (ok-call "list") "announcements"))))
      (ok (equal '("fix-1") (field-of "lane" (jget (ok-call "list" "host" "mac") "announcements"))))
      (ok (equal '("docs-2") (field-of "lane" (jget (ok-call "list" "repo" "cl-stack") "announcements"))))
      (ok (equal '("fix-1") (field-of "lane" (jget (ok-call "who" "pid" 42) "announcements"))))
      (ok (equal '("fix-1") (field-of "lane" (jget (ok-call "who" "host" "mac" "path" "/w/json-protocol/src")
                                                   "announcements"))))
      (ok (equalp #() (jget (ok-call "who" "path" "/w/json") "announcements"))))
    (testing "release"
      (ok (eq t (jget (ok-call "release" "lane" "fix-1") "released")))
      (ok (eq nil (jget (ok-call "release" "lane" "fix-1") "released")))
      (ok (null (collab-protocol:list-announcements *store* :lane "fix-1"))))
    (testing "heartbeat of an unknown lane: lane-not-found"
      (multiple-value-bind (data error text) (collab "heartbeat" "lane" "fix-1")
        (ok (eq t error))
        (ok (equal "lane-not-found" (jget data "error")))
        (ok (search "fix-1" (jget data "message")))
        (ok (search "fix-1" text))))))

(deftest a-lane-with-two-items-releases-one
  (with-collab ()
    (ok-call "announce" "lane" "l" "host" "mac" "item" "r#1" "repo" "r")
    (ok-call "announce" "lane" "l" "host" "mac" "item" "s#2" "repo" "s" "ttl" 10)
    (ok (equal '("r#1" "s#2") (field-of "item" (jget (ok-call "list") "announcements")))
        "one record per item")
    (testing "heartbeat with an item touches that record only"
      (setf *now* 1005)
      (let ((as (jget (ok-call "heartbeat" "lane" "l" "item" "s#2" "state" "idle") "announcements")))
        (ok (equal '("s#2") (field-of "item" as)))
        (ok (equal '(1015) (field-of "expiresAt" as))))
      (ok (equal '("working" "idle") (field-of "state" (jget (ok-call "list") "announcements")))))
    (testing "heartbeat without an item touches every record"
      (ok (equal '("r#1" "s#2")
                 (field-of "item" (jget (ok-call "heartbeat" "lane" "l") "announcements")))))
    (testing "gap lists each record and each busy lane once"
      (ok-call "heartbeat" "lane" "l" "item" "s#2" "state" "working")
      (let ((gap (ok-call "gap" "host" "mac")))
        (ok (equal '("r#1" "s#2") (field-of "item" (jget gap "lanes"))))
        (ok (equalp #("l") (jget gap "busy")))))
    (testing "release with an item keeps the other"
      (ok (eq t (jget (ok-call "release" "lane" "l" "item" "r#1") "released")))
      (ok (equal '("s#2") (field-of "item" (jget (ok-call "list") "announcements"))))
      (ok (eq nil (jget (ok-call "release" "lane" "l" "item" "r#1") "released"))))
    (testing "release without an item drops the rest"
      (ok (eq t (jget (ok-call "release" "lane" "l") "released")))
      (ok (equalp #() (jget (ok-call "list") "announcements"))))))

(deftest announce-reports-a-shared-checkout
  (with-collab ()
    (ok (equalp #() (jget (ok-call "announce" "lane" "a" "host" "mac" "path" "/w/r1") "sharedWith")))
    (ok (equalp #("a") (jget (ok-call "announce" "lane" "b" "host" "mac" "path" "/w/r1/") "sharedWith")))
    (testing "another host: not shared"
      (ok (equalp #() (jget (ok-call "announce" "lane" "c" "host" "win" "path" "/w/r1") "sharedWith"))))
    (testing "both records are stored"
      (ok (= 3 (length (jget (ok-call "list") "announcements")))))))

(deftest expired-lanes-leave-the-lists
  (with-collab ()
    (ok-call "announce" "lane" "a" "host" "mac" "ttl" 10)
    (setf *now* 1010)
    (ok (equalp #() (jget (ok-call "list") "announcements")))
    (ok (tool-error-p "lane-not-found" "heartbeat" "lane" "a"))))

;;; Version reservations

(deftest reserve-refuses-a-held-version
  (with-collab ()
    (let ((r (jget (ok-call "reserve" "repo" "json-protocol" "version" "0.4.0" "lane" "a") "reservation")))
      (ok (equal '("expiresAt" "lane" "repo" "version") (keys-of r)))
      (ok (equal "0.4.0" (jget r "version")))
      (ok (equal 1300 (jget r "expiresAt")) "the store lease"))
    (multiple-value-bind (data error) (collab "reserve" "repo" "json-protocol" "version" "0.4.0" "lane" "b")
      (ok (eq t error))
      (ok (equal "version-held" (jget data "error")))
      (ok (search "0.4.0" (jget data "message"))))
    (testing "next: true takes the first free version after it"
      (let ((r (jget (ok-call "reserve" "repo" "json-protocol" "version" "0.4.0" "lane" "b" "next" t)
                     "reservation")))
        (ok (equal "0.5.0" (jget r "version")))
        (ok (equal "b" (jget r "lane")))))
    (testing "release-version"
      (ok (eq t (jget (ok-call "release-version" "repo" "json-protocol" "version" "0.5.0" "lane" "b")
                      "released")))
      (ok (eq nil (jget (ok-call "release-version" "repo" "json-protocol" "version" "0.5.0" "lane" "b")
                        "released"))))))

(deftest published-and-repo-created-post-notices
  (with-collab ()
    (ok-call "reserve" "repo" "r" "version" "1.2.0" "lane" "a")
    (let ((m (jget (ok-call "published" "repo" "r" "version" "1.2.0" "lane" "a" "host" "mac") "message")))
      (ok (equal "repo:r" (jget m "topic")))
      (ok (equal "notice" (jget m "kind")))
      (ok (equal "published" (jget m "data" "event")))
      (ok (equal "1.2.0" (jget m "data" "version")))
      (ok (equal "a" (jget m "author")))
      (ok (equal "mac" (jget m "host"))))
    (ok (collab-protocol:version-published-p *store* "r" "1.2.0"))
    (ok (tool-error-p "version-published" "reserve" "repo" "r" "version" "1.2.0" "lane" "b"))
    (let ((m (jget (ok-call "repo-created" "repo" "new-protocol") "message")))
      (ok (equal "everyone" (jget m "topic")))
      (ok (equal "repo-created" (jget m "data" "event")))
      (ok (equal "new-protocol" (jget m "data" "repo")))
      (ok (eq :null (jget m "author"))))))
