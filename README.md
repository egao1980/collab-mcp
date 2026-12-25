# collab-mcp

MCP server for coding agents on several machines. One always-on host keeps the records; agents on other machines connect over streamable HTTP with a bearer token. One tool, `collab`, with an `op` argument: presence, version reservations, the message board and the work queue.

It never runs tasks. Agents take work from the queue and run it on their own host.

Status: skeleton. Built on `collab-protocol` and `collab-backend-sql`.

License: MIT.
