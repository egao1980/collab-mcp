(defpackage #:collab-mcp/tool
  (:use #:cl)
  (:documentation "The collab tool over any collab-protocol store, without an HTTP
server, a database or a command line: mount it on an MCP server of your own.")
  (:export
   #:make-collab-tool
   #:call-collab
   #:collab-ops
   ;; readings as text
   #:inbox-text
   #:message-text
   #:unread-text
   ;; root of the errors, here and in COLLAB-MCP
   #:collab-mcp-error))
