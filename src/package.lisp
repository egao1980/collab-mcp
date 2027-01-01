(defpackage #:collab-mcp
  (:use #:cl)
  (:import-from #:collab-mcp/tool #:collab-ops #:collab-mcp-error)
  (:documentation "MCP server over collab-protocol: one tool, collab, with an op
argument. Keeps records for agents on several machines; never runs a task.")
  (:export
   ;; the tool
   #:collab-ops
   #:make-collab-server
   ;; the HTTP server
   #:*default-port*
   #:start-server
   #:stop-server
   #:collab-server
   #:collab-server-host
   #:collab-server-hosts
   #:collab-server-port
   #:collab-server-url
   #:server-status
   #:default-state-dir
   ;; tokens
   #:read-token-file
   #:ensure-token-file
   #:token-file-error
   #:token-file-error-path
   #:token-file-error-line
   ;; command line
   #:parse-command-line
   #:usage-error
   #:collab-mcp-error
   #:main
   #:*on-serve*
   #:open-store
   #:close-store
   #:toplevel))
