---
system: collab-mcp
test-system: collab-mcp/tests
brief: README.md
---

# collab-mcp slice 1: the collab tool, HTTP server and command line

Implement what the "Slice 1 brief" in README.md describes, in `src/` (and
the main system's `:depends-on` / `:components` in `collab-mcp.asd`), until
`cl-repo test` of `collab-mcp` passes all 26 cases in `tests/`.

- `src/package.lisp` already exports the public API; keep those names.
- Ops call collab-protocol 0.2.0 generic functions only (public exports).
- Results are plain JSON-able data; errors are tool errors listing the ops.
- The server never executes a task; a board message is returned as data.
- HTTP: mcp-backend-streamable-http 0.7.0 `make-mcp-app` + `bearer-authenticator`
  on http-server-backend-async; `/health` without a token.
- Command line `main`: serve, status, stop (lisp-mcp shared server shape).
- Lisp edits through the lisp-code MCP server; live image first, cl-repo test last.
- Do not edit `tests/`, this file or README.md.
