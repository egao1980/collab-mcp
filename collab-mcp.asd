(defsystem "collab-mcp"
  :version "0.8.0"
  :description "MCP server for agents on several machines: presence, version reservations, a message board and a work queue; one tool, collab"
  :author "Nikolai Matiushev"
  :license "MIT"
  :depends-on ((:version "collab-protocol" "0.7.0")
               "collab-mcp/tool"
               (:version "collab-backend-sql" "0.6.0")
               (:version "mcp-protocol" "0.9.0")
               (:version "mcp-backend-streamable-http" "0.7.0")
               (:version "http-server-backend-async" "0.3.1")
               (:version "rpc-protocol" "0.4.0")
               (:version "http-server-protocol" "0.10.0")
               ;; server-status brings its own client: the stack's HTTP on libuv
               (:version "http-protocol" "0.13.0")
               (:version "http-backend-async" "0.8.1")
               (:feature :abcl "http-backend-java")
               (:version "event-backend-libuv" "0.2.14")
               (:version "event-protocol" "0.8.1")
               (:version "json-protocol" "0.20.0")
               ;; tokens: 32 CSPRNG octets (OpenSSL RAND_bytes through cl-stack-ssl)
               (:version "crypto-protocol" "0.11.0")
               "cl-stack-ssl"
               (:version "encoding-protocol" "0.20.1")
               ;; serve / stop: signals, pids, kill
               (:version "process-protocol" "0.18.0")
               (:version "sysinfo-protocol" "0.1.3")
               (:feature :darwin "sysinfo-backend-darwin")
               (:feature :linux "sysinfo-backend-linux")
               (:feature :windows "sysinfo-backend-windows")
               (:version "cl-stack-pathlib" "0.25.1")
               (:version "process-backend-uiop" "0.8.0")
               ;; the command line
               (:version "cli-protocol" "0.7.0")
               (:version "cli-backend-clingon" "0.5.0"))
  :pathname "src"
  :serial t
  :components ((:file "package")
               (:file "conditions")
               (:file "tokens")
               (:file "server")
               (:file "cli"))
  :in-order-to ((test-op (test-op "collab-mcp/tests"))))

;; The tool alone, to mount on another MCP server: no HTTP server, SQL or CLI.
(defsystem "collab-mcp/tool"
  :description "The collab MCP tool over any collab-protocol store"
  :depends-on ((:version "collab-protocol" "0.7.0")
               (:version "mcp-protocol" "0.9.0")
               ;; both already under mcp-protocol: the result text, the caller's principal
               (:version "json-protocol" "0.20.0")
               (:version "rpc-protocol" "0.4.0"))
  :pathname "src/tool"
  :serial t
  :components ((:file "package")
               (:file "conditions")
               (:file "wire")
               (:file "reading")
               (:file "ops")
               (:file "tool")))

(defsystem "collab-mcp/tests"
  :depends-on ("collab-mcp"
               "collab-mcp/tool"
               (:version "collab-protocol" "0.7.0")
               (:version "mcp-protocol" "0.9.0")
               (:version "rpc-backend-inprocess" "0.1.0")
               (:version "mcp-backend-streamable-http" "0.7.0")
               (:version "http-protocol" "0.13.0")
               (:version "http-backend-async" "0.8.1")
               (:feature :abcl "http-server-backend-async/tests")
               (:version "event-backend-libuv" "0.2.14")
               (:version "event-protocol" "0.8.1")
               (:version "process-protocol" "0.18.0")
               (:version "sysinfo-protocol" "0.1.3")
               (:version "concurrency-protocol" "0.2.0")
               (:version "rove" "0.15.1")
               "babel"
               (:version "json-protocol" "0.20.0"))
  :pathname "tests"
  :serial t
  :components ((:file "package")
               (:file "helpers")
               (:file "tool-test")
               (:file "board-test")
               (:file "inbox-test")
               (:file "queue-test")
               (:file "bid-test")
               (:file "gap-test")
               (:file "http-test")
               (:file "cli-test")
               (:file "client-test")
               (:file "lan-test")
               (:file "wire-test")
               (:file "delete-test")
               (:file "mount-test"))
  :perform (test-op (o c)
                    (unless (symbol-call :rove :run c)
                      (error "Tests failed: ~A" (component-name c)))))
