(in-package #:collab-mcp/tool)

;;; Lisp <-> JSON data, in json-protocol's mapping: objects are EQUAL hash
;;; tables with string keys, arrays vectors, :NULL null, T / NIL true / false.

(defun obj (&rest kvs)
  "A JSON object of the name / value pairs KVS."
  (let ((h (make-hash-table :test #'equal)))
    (loop for (k v) on kvs by #'cddr do (setf (gethash k h) v))
    h))

(defun nullable (x)
  "X, or :NULL for NIL."
  (if (null x) :null x))

(defun enum-json (keyword)
  "A keyword enumeration value as a lower-case string; NIL → :NULL."
  (if keyword (string-downcase (symbol-name keyword)) :null))

(defun enum-value (string choices)
  "The keyword of CHOICES whose lower-case name is STRING, or NIL."
  (and (stringp string)
       (find string choices :key (lambda (k) (string-downcase (symbol-name k)))
                            :test #'string=)))

;;; Topics: everyone, repo:NAME, lane:NAME, host:ID.

(defparameter +topic-prefixes+ '(("repo:" . :repo) ("lane:" . :lane) ("host:" . :host)))

(defun topic-json (topic)
  (if (eq topic :everyone)
      "everyone"
      (format nil "~(~A~):~A" (first topic) (second topic))))

(defun topic-value (string)
  "The topic STRING names, or NIL when it names none."
  (when (stringp string)
    (if (string= string "everyone")
        :everyone
        (loop for (prefix . kind) in +topic-prefixes+
              when (and (> (length string) (length prefix))
                        (string= prefix string :end2 (length prefix)))
                return (list kind (subseq string (length prefix)))))))

;;; offers / needs / data. In: an object becomes a plist. A member name of
;;; +KNOWN-KEYS+ (lower case, exactly) is a keyword key; every other name stays a
;;; string, kept with its value under :EXTRA as ("name" value ...), so caller
;;; input never interns a symbol (collab-mcp#8). Keys sorted by name; an array a
;;; list, null NIL. Out: the reverse; a keyword value is a lower-case string.

(defparameter +known-keys+
  '(:arch :at-least :at-most :branch :cores :cpu :cwd :device :devices :disk :gpu :has :host
    :id :implementation :issue :item :kind :lane :lisp :lisps :memory :name :note :one-of :os
    :path :pr :ref :repo :repos :tag :tags :url :version :versions)
  "Object member names that become keyword keys. Not :EXTRA.")

(defun known-key (name)
  "The keyword of +KNOWN-KEYS+ whose lower-case name is NAME, or NIL."
  (find name +known-keys+ :key (lambda (k) (string-downcase (symbol-name k))) :test #'string=))

(defun json-plain (value)
  "JSON VALUE as collab-protocol plain data."
  (cond ((hash-table-p value) (json-plist value))
        ((stringp value) value)
        ((vectorp value) (map 'list #'json-plain value))
        ((eq value :null) nil)
        (t value)))

(defun json-plist (object)
  "The JSON OBJECT as a plist: known names as keywords, the rest under :EXTRA."
  (let ((known '()) (extra '()))
    (dolist (k (sort (loop for k being the hash-keys of object collect k) #'string<))
      (let ((value (json-plain (gethash k object)))
            (key (known-key k)))
        (if key
            (setf known (list* value key known))
            (setf extra (list* value k extra)))))
    (append (nreverse known) (when extra (list :extra (nreverse extra))))))

(defun plist-like-p (list)
  (and (consp list)
       (evenp (length list))
       (loop for (k) on list by #'cddr always (keywordp k))))

(defun plain-json (value)
  "Plain data VALUE as JSON data."
  (cond ((plist-like-p value) (plist-json value))
        ((consp value) (map 'vector #'plain-json value))
        ((member value '(nil t)) value)
        ((keywordp value) (string-downcase (symbol-name value)))
        (t value)))

(defun extra-pairs-p (value)
  "True when VALUE is an :EXTRA list: (\"name\" value ...)."
  (and (consp value)
       (evenp (length value))
       (loop for (k) on value by #'cddr always (stringp k))))

(defun plist-json (plist)
  "PLIST as a JSON object with lower-case names, the :EXTRA pairs as they came; NIL → {}."
  (let ((h (obj)))
    (loop for (k v) on plist by #'cddr
          do (if (and (eq k :extra) (extra-pairs-p v))
                 (loop for (name value) on v by #'cddr
                       do (setf (gethash name h) (plain-json value)))
                 (setf (gethash (string-downcase (symbol-name k)) h) (plain-json v))))
    h))

(defun data-json (data)
  "A record's DATA: null when absent."
  (if (null data) :null (plain-json data)))

;;; Records, with the brief's member names.

(defun host-json (host)
  (obj "id" (collab-protocol:host-id host)
       "os" (nullable (collab-protocol:host-os host))
       "arch" (nullable (collab-protocol:host-arch host))
       "offers" (plist-json (collab-protocol:host-offers host))
       "lastSeen" (collab-protocol:host-last-seen host)))

(defun announcement-json (a)
  (obj "lane" (collab-protocol:announcement-lane a)
       "host" (collab-protocol:announcement-host a)
       "repo" (nullable (collab-protocol:announcement-repo a))
       "path" (nullable (collab-protocol:announcement-path a))
       "item" (nullable (collab-protocol:announcement-item a))
       "branch" (nullable (collab-protocol:announcement-branch a))
       "pids" (coerce (collab-protocol:announcement-pids a) 'vector)
       "state" (enum-json (collab-protocol:announcement-state a))
       "expiresAt" (collab-protocol:announcement-expires-at a)))

(defun reservation-json (r)
  (obj "repo" (collab-protocol:reservation-repo r)
       "version" (collab-protocol:reservation-version r)
       "lane" (collab-protocol:reservation-lane r)
       "expiresAt" (collab-protocol:reservation-expires-at r)))

(defun message-json (m)
  (let ((object (obj "cursor" (collab-protocol:message-cursor m)
                     "time" (collab-protocol:message-time m)
                     "topic" (topic-json (collab-protocol:message-topic m))
                     "kind" (enum-json (collab-protocol:message-kind m))
                     "text" (collab-protocol:message-text m)
                     "author" (nullable (collab-protocol:message-author m))
                     "host" (nullable (collab-protocol:message-host m))
                     "data" (data-json (collab-protocol:message-data m)))))
    ;; members a message has only when they say something
    (loop for (name value) in `(("replyTo" ,(collab-protocol:message-reply-to m))
                                ("key" ,(collab-protocol:message-key m))
                                ("expiresAt" ,(collab-protocol:message-expires-at m))
                                ("answeredBy" ,(collab-protocol:message-answered-by m))
                                ("replacedBy" ,(collab-protocol:message-replaced-by m)))
          when value
            do (setf (gethash name object) value))
    object))

(defun number-json (x)
  "X, or :NULL for NIL. JSON has no ratios."
  (if (typep x 'ratio) (float x 1d0) (nullable x)))

(defun bid-json (bid)
  (obj "lane" (collab-protocol:bid-lane bid)
       "host" (nullable (collab-protocol:bid-host bid))
       "offers" (plist-json (collab-protocol:bid-offers bid))
       "fit" (nullable (collab-protocol:bid-fit bid))
       "cost" (number-json (collab-protocol:bid-cost bid))
       "readyAt" (number-json (collab-protocol:bid-ready-at bid))
       "time" (collab-protocol:bid-time bid)))

(defun task-json (task)
  (let ((object (obj "id" (collab-protocol:task-id task)
                     "what" (collab-protocol:task-what task)
                     "asker" (collab-protocol:task-asker task)
                     "askerHost" (nullable (collab-protocol:task-asker-host task))
                     "item" (nullable (collab-protocol:task-item task))
                     "needs" (plist-json (collab-protocol:task-needs task))
                     "data" (data-json (collab-protocol:task-data task))
                     "state" (enum-json (collab-protocol:task-state task))
                     "taker" (nullable (collab-protocol:task-taker task))
                     "takerHost" (nullable (collab-protocol:task-taker-host task))
                     "outcome" (enum-json (collab-protocol:task-outcome task))
                     "log" (nullable (collab-protocol:task-log task))
                     "ref" (nullable (collab-protocol:task-ref task))
                     "postedAt" (collab-protocol:task-posted-at task)))
        (call (collab-protocol:task-call task)))
    ;; a task for the first taker has the members it always had
    (when call
      (setf (gethash "by" object) (json-list #'enum-json (getf call :by))
            (gethash "until" object) (number-json (getf call :until))
            (gethash "bids" object) (json-list #'bid-json (collab-protocol:task-bids task))))
    object))

(defun why-json (why)
  "The plist of EXPLAIN-TASK."
  (obj "task" (getf why :task)
       "state" (enum-json (getf why :state))
       "taker" (nullable (getf why :taker))
       "bid" (getf why :bid)
       "unmet" (json-list (lambda (unmet)
                            (destructuring-bind (&key key need (offered :null)) unmet
                              (obj "key" (enum-json key) "need" (plain-json need)
                                   "offered" (if (eq offered :null) offered (plain-json offered)))))
                          (getf why :unmet))
       "lostTo" (nullable (getf why :lost-to))
       "on" (enum-json (getf why :on))))

(defun json-list (function items)
  "ITEMS through FUNCTION, as a JSON array."
  (map 'vector function items))
