(defsystem "collab-mcp"
  :version "0.1.0"
  :description "MCP server for agents on several machines: presence, version reservations, a message board and a work queue; one tool, collab"
  :author "Nikolai Matiushev"
  :license "MIT"
  :depends-on ((:version "collab-protocol" "0.2.0")
               (:version "mcp-protocol" "0.9.0")
               (:version "mcp-backend-streamable-http" "0.7.0")
               (:version "http-server-backend-async" "0.1.1")
               (:version "rpc-protocol" "0.4.0"))
  :pathname "src"
  :serial t
  :components ((:file "package"))
  :in-order-to ((test-op (test-op "collab-mcp/tests"))))

(defsystem "collab-mcp/tests"
  :depends-on ("collab-mcp"
               (:version "collab-protocol" "0.2.0")
               (:version "mcp-protocol" "0.9.0")
               (:version "rpc-backend-inprocess" "0.1.0")
               (:version "mcp-backend-streamable-http" "0.7.0")
               (:version "http-protocol" "0.13.0")
               (:version "http-backend-async" "0.8.1")
               (:version "event-backend-libuv" "0.2.14")
               (:version "event-protocol" "0.8.1")
               (:version "rove" "0.15.1")
               "babel")
  :pathname "tests"
  :serial t
  :components ((:file "package")
               (:file "helpers")
               (:file "tool-test")
               (:file "board-test")
               (:file "queue-test")
               (:file "gap-test")
               (:file "http-test")
               (:file "cli-test"))
  :perform (test-op (o c)
                    (unless (symbol-call :rove :run c)
                      (error "Tests failed: ~A" (component-name c)))))
