(in-package #:collab-mcp/tests)

;;; gap: may the host's server restart now? Every live lane on the host
;;; must say it is idle (its heartbeat state).

(deftest gap-on-an-empty-host-is-idle
  (with-collab ()
    (let ((gap (ok-call "gap" "host" "mac")))
      (ok (equal '("busy" "host" "idle" "lanes") (keys-of gap)))
      (ok (equal "mac" (jget gap "host")))
      (ok (eq t (jget gap "idle")))
      (ok (equalp #() (jget gap "lanes")))
      (ok (equalp #() (jget gap "busy"))))))

(deftest gap-waits-for-every-lane-on-the-host
  (with-collab ()
    (ok-call "announce" "lane" "b" "host" "mac")
    (ok-call "announce" "lane" "a" "host" "mac" "state" "idle")
    (ok-call "announce" "lane" "w" "host" "win")
    (let ((gap (ok-call "gap" "host" "mac")))
      (ok (eq nil (jget gap "idle")))
      (ok (equalp #("b") (jget gap "busy")))
      (ok (equal '("a" "b") (field-of "lane" (jget gap "lanes"))))
      (ok (equal '("item" "lane" "state") (keys-of (jget gap "lanes" 0))))
      (ok (equal '("idle" "working") (field-of "state" (jget gap "lanes")))))
    (testing "paused is not idle"
      (ok-call "heartbeat" "lane" "b" "state" "paused")
      (ok (eq nil (jget (ok-call "gap" "host" "mac") "idle"))))
    (testing "the last lane goes idle: a gap"
      (ok-call "heartbeat" "lane" "b" "state" "idle")
      (let ((gap (ok-call "gap" "host" "mac")))
        (ok (eq t (jget gap "idle")))
        (ok (equalp #() (jget gap "busy")))))
    (testing "a busy lane on another host does not count"
      (ok (eq nil (jget (ok-call "gap" "host" "win") "idle"))))
    (testing "an expired lane does not count"
      (ok-call "announce" "lane" "c" "host" "mac" "ttl" 5)
      (ok (eq nil (jget (ok-call "gap" "host" "mac") "idle")))
      (setf *now* 1005)
      (ok (eq t (jget (ok-call "gap" "host" "mac") "idle"))))
    (testing "gap needs a host"
      (ok (tool-error-p "bad-arguments" "gap")))))
