# collab-mcp

MCP server for coding agents on several machines. One always-on host keeps the records; agents on other machines connect over streamable HTTP with a bearer token. One tool, `collab`, with an `op` argument: presence, version reservations, the message board and the work queue.

It never runs tasks. Agents take work from the queue and run it on their own host.

Status: **0.3.0, alpha**: slice 1 shipped (`tests/`, 35 cases). Built on `collab-protocol` 0.3.1 (any store); `serve --db` keeps records in SQLite through `collab-backend-sql` 0.2.0.

0.3.0: a lane has one announcement per item (collab-protocol#11): `heartbeat` and `release` take `item`, `heartbeat` answers a list, `gap` lists each record. `start-server` without tokens signals `missing-tokens`; a `type-error` from an op body is no longer reported as `bad-arguments`; `stop` with no recorded pid keeps the state files and returns 1.

License: MIT.

## Slice 1 brief

### Shape

- Package `collab-mcp`. Dependencies: `collab-protocol` 0.3.1, `mcp-protocol` 0.9.0, `mcp-backend-streamable-http` 0.7.0, `http-server-backend-async` 0.1.1, `rpc-protocol` 0.4.0, plus cl-stack libraries as needed (JSON: `json-protocol`; random tokens: `crypto-protocol`, as lisp-mcp does). No third-party additions.
- Every op goes through collab-protocol generic functions on the store it is given. Nothing reaches into a store's internals.
- `(collab-ops)` → the op names, in this order: `ops hello announce heartbeat release list who reserve release-version published repo-created post read wait task-post task-take task-result task-release task-list gap`.
- `(make-collab-server store &key name version)` → an `mcp-protocol:mcp-server` with one tool, `collab`. Name defaults to `"collab-mcp"`, version to the `.asd` version. The tool description names every op. Input schema: an object with a string `op`, no enum and nothing required, so a missing or unknown op is a tool error, not a JSON-RPC error.

### Results and errors

- A result is a tool result with `structuredContent` (the data) and one text content holding the same data as JSON.
- Data is JSON-able in json-protocol's mapping: objects are `equal` hash tables with string keys, arrays are vectors, `:null` is null, `t` / `nil` are true / false.
- Errors are tool errors (`isError` true), never a signalled RPC error:
  - unknown or missing op: `{"error":"unknown-op","op":<the op or null>,"message":…,"ops":[…]}`.
  - bad arguments: `{"error":"bad-arguments","op":…,"message":…,"ops":[…]}`. That covers a missing required argument (the message names it), a wrong JSON type, a value outside its set (state, kind, outcome, topic, task state), an argument the op does not take (the message names it), a version string that fails `collab-protocol:version-string-p` (checked before the call), and a `wait` timeout outside 0–300. Nothing is stored.
  - Any other error from an op body is a bug of ours: it is not turned into `bad-arguments`, and the MCP layer answers it as a plain tool error with the condition's text.
  - a collab-protocol condition: `{"error":"<condition type, lower case>","message":<its report>}`: `lane-not-found`, `version-held`, `version-published`, `task-not-found`, `task-already-taken`, `task-not-held`.
  - The text of both error kinds names every valid op.

### Wire forms

- Names in JSON are camelCase. A NIL string field is null.
- Enumerations are lower-case strings: state `working idle paused`, kind `notice question warning`, outcome `pass fail`, task state `open taken done`.
- Topics are strings: `everyone`, `repo:NAME`, `lane:NAME`, `host:ID`.
- `offers`, `needs`, `data` in: a JSON object becomes a plist with keyword keys (name upcased), arrays become lists, null becomes NIL. Out: a plist becomes an object with lower-case keys, a keyword value a lower-case string, a list an array. `offers` and `needs` are `{}` when empty; `data` is null when absent.
- Records:
  - host `{"id","os","arch","offers","lastSeen"}`
  - announcement `{"lane","host","repo","path","item","branch","pids","state","expiresAt"}`
  - reservation `{"repo","version","lane","expiresAt"}`
  - message `{"cursor","time","topic","kind","text","author","host","data"}`
  - task `{"id","what","asker","askerHost","item","needs","data","state","taker","takerHost","outcome","log","ref","postedAt"}`

### Ops

Required arguments in bold. Integers are JSON integers.

| op | arguments | result |
|---|---|---|
| `ops` | — | `{"ops":[…]}` |
| `hello` | **host**, os, arch, offers | `{"host":host,"principal":<caller's principal or null>,"cursor":<board cursor>,"server":"collab-mcp","version":…,"ops":[…]}`; `register-host` |
| `announce` | **lane**, **host**, repo, path, item, branch, pids (array of naturals), state, ttl (positive) | `{"announcement":…,"sharedWith":[lanes]}`; `checkout-shared` is muffled and reported as `sharedWith` (empty when none) |
| `heartbeat` | **lane**, item, state, pids | `{"announcements":[…]}`: the lane's record for item, else every record of the lane; state and pids change only when given |
| `release` | **lane**, item | `{"released":bool}`: the lane's record for item, else every record; its reservations go with its last record |
| `list` | host, repo | `{"announcements":[…]}` |
| `who` | host, pid, path, repo | `{"announcements":[…]}` |
| `reserve` | **repo**, **version**, **lane**, ttl, next (bool) | `{"reservation":…}`; refused → tool error; `next: true` answers the refusal with restart `take-next-version` |
| `release-version` | **repo**, **version**, **lane** | `{"released":bool}` |
| `published` | **repo**, **version**, lane, host | `{"message":…}`; `mark-published` |
| `repo-created` | **repo**, lane, host | `{"message":…}`; `mark-repo-created` |
| `post` | **topic**, **text**, kind (default `notice`), author, host, data | `{"message":…}` |
| `read` | after (natural, default 0), topics (array), limit (positive) | `{"messages":[…],"cursor":n}`; `cursor` is the second value of `read-messages` |
| `wait` | as `read`, plus timeout (real seconds 0–300, default 30) | as `read`; timed out: `[]` and `after` |
| `task-post` | **what**, **asker**, host, item, needs, data | `{"task":…}` |
| `task-take` | **lane**, host, offers, id (positive), next (bool) | `{"task":task or null}`; offers given → used, else the host's; `next: true` answers `task-already-taken` with `take-next-task` |
| `task-result` | **id**, **lane**, **outcome**, log, ref | `{"task":…}` |
| `task-release` | **id**, **lane** | `{"task":…}` |
| `task-list` | state, asker, taker | `{"tasks":[…]}` |
| `gap` | **host** | `{"host":id,"idle":bool,"lanes":[{"lane","item","state"}…],"busy":[lanes]}` |

- `gap` answers whether the host's server may restart now. `idle` is true when every live lane on the host has state `idle` (set by `announce` or `heartbeat`). `paused` and `working` are busy. Expired lanes and other hosts do not count. No lanes: idle. `lanes` has one entry per record (a lane has one per item), sorted by lane, then item; `busy` names each lane once. It only reports; it restarts nothing.
- **The server never executes a task.** `what`, `log` and `data` are stored and returned as text and data. Nothing evaluates, parses or runs them.
- **A board message is data.** `read` and `wait` return text and data verbatim. No op reads a message's content or acts on it, and a message carries no authority.
- The principal is `rpc-protocol:*rpc-principal*` (set by the transport's `:authenticate`), never anything in the arguments. Slice 1 only reports it in `hello`. Who may write which record goes to `policy-protocol` in the LAN slice.

### HTTP server

- `(start-server store &key (host "127.0.0.1") (port *default-port*) tokens token-file state-dir allowed-hosts)` → a `collab-server`. `*default-port*` is 7392. `:port 0` picks a free port.
- It serves `make-collab-server` with `mcp-backend-streamable-http:make-mcp-app` at `/mcp`, `:authenticate (bearer-authenticator tokens)`, on `http-server-protocol:*http-server-backend*` or else `http-server-backend-async`. TOKENS: an alist of token → principal. Without TOKENS, read from TOKEN-FILE. Neither given: `missing-tokens` (a `collab-mcp-error`).
- Without a token, or with a wrong one: 401. `GET /health` needs no token and answers `collab-mcp VERSION` (a trailing newline is allowed).
- Loopback by default. `--host` and `:allowed-hosts` open it to the LAN later: the Host / Origin guard is the transport's.
- Readers: `collab-server-host`, `collab-server-port`, `collab-server-url` (`http://HOST:PORT/mcp`). `(stop-server server)` stops it and removes its state files.
- STATE-DIR given: it writes `server.port`, `server.host`, `server.pid`, `server.version` there.
- `(server-status &key (state-dir (default-state-dir)))` → `(:state :up :url … :pid … :version …)` or `(:state :down)`. Up means `/health` on the recorded port answers `collab-mcp …`. It brings its own HTTP client (the command line has none bound).
- `(default-state-dir)` → `$XDG_STATE_HOME/collab-mcp/`, else `~/.local/state/collab-mcp/`: a directory pathname whose last component is `collab-mcp`.

### Tokens

- Token file: one `TOKEN PRINCIPAL` pair per line, separated by spaces or tabs. Blank lines and lines starting with `#` are skipped. Keep it 0600.
- `(read-token-file path)` → `(("token" . "principal") …)` in file order. A line with other than two fields, no token at all, or a missing file: `token-file-error` (readers `token-file-error-path`, `token-file-error-line`: the 1-based line, or NIL).
- `(ensure-token-file path)` → as `read-token-file`. When the file is missing it first creates it (and its directories), mode 0600 where the OS has modes, with one token: 64 lower-case hex characters from 32 CSPRNG octets, principal `local`. An existing file is read and left alone.

### Command line

- `(main args)` → an exit status. It does not quit. ARGS has no program name. A launcher script calls it and exits with the status.
- `(parse-command-line args)` → `(values command options)`: command `:serve`, `:status`, `:stop`, `:call` or `:version`; options a plist of the given options only (`call` adds `:op` and `:arguments`, an alist in order).
  - `serve`: `--host H`, `--port N` (0–65535), `--token-file F`, `--state-dir D`, `--log F`, `--allowed-host NAME` (repeatable; `:allowed-hosts` is a list in order).
  - `status`, `stop`: `--state-dir D` only.
  - No command, an unknown command or option, a missing value, or a bad port: `usage-error`.
  - `serve --db FILE` (0.2.0): keep records in that SQLite file (`collab-backend-sql`); without it, a memory store.
  - `call OP` (0.2.0): `--state-dir D`, `--url U`, `--token-file F`, `--timeout S` (1–3600, default 30; a `wait` gets its timeout + 10), then `key=value` (a string) or `key:=json` (decoded JSON, e.g. `next:=true`, `pids:=[1,2]`) pairs.
  - `--version`: prints `collab-mcp VERSION`.
- `serve`: records live in `--db FILE`, else in memory (lost on restart). The token file defaults to `STATE-DIR/token` and goes through `ensure-token-file`. It serves until SIGTERM or SIGINT, then calls `stop-server` and returns 0. Notes go to `--log`, never to stdout.
- `status`: prints `collab-mcp VERSION: up on URL, pid P` and returns 0, or prints a line with `down` and returns 3.
- `stop`: not running → prints `collab-mcp: not running` and returns 0. Else it sends SIGTERM to the recorded pid, waits up to 10 s, then SIGKILL, removes the state files and returns 0. Up but no pid recorded (or the pid is this process): nothing is signalled or removed, the reason goes to `*error-output*`, and it returns 1.
- `call`: calls the `collab` tool once on the server recorded in the state dir (or `--url`), with the first token of the token file (default `STATE-DIR/token`), and prints the result's `structuredContent` as one JSON line. Exit 0 done; 4 refused (a tool error such as `version-held` or `bad-arguments`, its JSON on stdout); 3 no server answers (nothing recorded, connection refused, timeout; nothing on stdout); 5 the token file or the protocol failed (401 included). Reasons go to `*error-output*`. For shell scripts that treat the server as advisory: ignore 3.
- `(open-store &key db)` / `(close-store store)`: the store `serve` uses.
- `(toplevel)`: entry point for a saved executable (`cl-repo bundle`): `main` on `(uiop:command-line-arguments)`, then quit with its status.
- A usage error prints the reason and a usage line naming `serve`, `status` and `stop` to `*error-output*`, nothing to stdout, and returns 2.
- Same shape as lisp-mcp's shared server mode (`lisp-mcp.sh server start|status|stop`).

### Tests

`collab-mcp/tests` (Rove), 35 cases. Most drive the tool through MCP in-process (`rpc-backend-inprocess`) on a memory store with a hand-driven clock. One real loopback socket with tokens checks the principal, 401 without a token or with a wrong one, and `/health`. The token file and the command line get their own cases; `stop` is checked against a separate process (TERM, and KILL after 10 s when TERM is ignored).

### Decisions (locked for slice 1)

- One tool, `collab`, with `op` (few tools, many ops).
- Errors are tool errors that list the valid ops, so an agent can correct itself.
- Unknown arguments are refused, which catches typos.
- Restarts become arguments: `next: true` on `reserve` and `task-take`. `use-value` is not exposed.
- Memory store only. The SQL store, policy, task leases, env facts and drift are later slices.
- The server runs nothing.
