(in-package #:collab-mcp/tests)

;;; The tool on an MCP server collab-mcp did not make, next to a tool of that server.

(defun host-server (store)
  "An MCP server of another program: its own tool, ping, and collab over STORE."
  (let ((server (make-instance 'mcp-protocol:mcp-server :name "other" :version "9.9.9")))
    (mcp-protocol:register-tool
     server
     (mcp-protocol:make-mcp-tool
      "ping"
      :handler (lambda (arguments)
                 (declare (ignore arguments))
                 (mcp-protocol:tool-result (list (mcp-protocol:make-text-content "pong"))))))
    (mcp-protocol:register-tool server (collab-mcp/tool:make-collab-tool store))
    server))

(deftest the-tool-mounts-on-another-server
  (let* ((*now* 1000)
         (*store* (make-store))
         (*client* (connect-in-process (host-server *store*))))
    (testing "next to the server's own tools"
      (ok (equal '("collab" "ping")
                 (sort (map 'list #'mcp-protocol:mcp-tool-name (mcp-protocol:list-tools *client*))
                       #'string<))))
    (testing "records go to the store it was given"
      (ok-call "announce" "lane" "l1" "host" "mac" "repo" "r1")
      (ok (equal '("l1")
                 (mapcar #'collab-protocol:announcement-lane
                         (collab-protocol:list-announcements *store*)))))
    (testing "hello names the tool's implementation, not the mounting server"
      (let ((hello (ok-call "hello" "host" "mac")))
        (ok (equal "collab-mcp" (jget hello "server")))
        (ok (equal (asdf:component-version (asdf:find-system "collab-mcp"))
                   (jget hello "version")))))
    (testing "readings are text"
      (ok-call "post" "topic" "lane:l1" "text" "hi" "author" "l2" "host" "win")
      (ok (search "\"hi\"" (nth-value 2 (collab "inbox" "lane" "l1" "host" "mac")))))
    (testing "a refusal is a tool error"
      (ok (tool-error-p "unknown-op" "frob")))))

(deftest call-collab-answers-without-a-server
  (let* ((*now* 1000)
         (store (make-store)))
    (ok (equalp (coerce (collab-mcp/tool:collab-ops) 'vector)
                (jget (collab-mcp/tool:call-collab store (obj "op" "ops"))
                      "structuredContent" "ops")))
    (ok (eq t (jget (collab-mcp/tool:call-collab store (obj "op" "frob")) "isError")))
    (testing "the text renderings"
      (collab-protocol:post-message store :everyone :warning "down" :author "l2" :host "win")
      (ok (search "\"down\""
                  (collab-mcp/tool:inbox-text (collab-protocol:read-inbox store "l1" "mac" :peek t)
                                              "l1" "mac" *now*)))
      (ok (stringp (collab-mcp/tool:unread-text store "mac" *now*))))))
