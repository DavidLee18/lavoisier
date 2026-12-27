<p align="center">
  <img src="lavoisier-logo.png" alt="Lavoisier" width="200">
</p>

# Lavoisier

A modular, **token-efficient** CLI coding agent in Rust with a provider-agnostic core
(**Anthropic + xAI native, plus Google Gemini**). The same agent brain drives the CLI today and a
multi-gateway "Hermes" service (HTTP/WebSocket, Matrix) tomorrow.

> Status: **complete** — provider streaming over SSE **and** xAI gRPC, the agent loop, fs/shell/
> context tools, the token-efficiency engine, session memory, gateways, AWS packaging, and the
> adaptive-token-optimisation learner are all implemented and tested. Live-verified against real
> `XAI_API_KEY`, `ANTHROPIC_API_KEY`, and `GOOGLE_API_KEY`. See [`ARCHITECTURE.md`](ARCHITECTURE.md)
> for the design.

## Why

LLM coding workloads are token-bound, and **the optimisation metric is total task tokens across
all round-trips, never per-call input.** Lavoisier treats token efficiency as a first-class design
goal at every layer:

- **Prompt caching** on stable prefixes via Anthropic's native Messages API (`cache_control:
  ephemeral`) — context is ordered immutable → stable → volatile so the cached prefix stays warm.
- **Cache-aware repo-skeleton prefix** — a tree-sitter outline of the whole repo, built once and
  pinned in the cached prefix, so the model has whole-repo structure without per-task reads.
- **File-skeleton extraction** — send signatures, elide bodies; Python docstrings kept.
- **AST-resolved symbol-dependency graph** drives the skeleton-radius knob `N` ("include full
  bodies for symbols within `N` hops of the edit target") — references resolved from identifier
  nodes, scope-aware (string/comment mentions and shadowing locals don't create edges). Cross-file
  edges are **import-ranked**: a candidate definer scores by how much of its path the referencing
  file's imports mention, and only the best tier survives. It ranks, it does not resolve — with no
  evidence it degrades to linking every definer, because a wrong resolver drops a true edge and a
  missing edge is invisible. `outline_files --focus` builds one graph across the given paths, so a
  dependency in another file is followed rather than lost at the boundary.
- **Hash-anchored edits** and **token-efficient diffs** instead of re-emitting whole files. A
  repeated edit target is addressable via an `after` landmark (a unique nearby line/snippet, on both
  `edit_anchored` and `str_replace`) — deliberately *not* a line number or occurrence index, which
  fail silently once the file shifts.
- **Multi-file batching** — `read_files`/`outline_files` fetch several files in one round-trip.
- **Adaptive Token Optimisation (ATO)** — an online tuner that learns per-archetype knob settings
  from realised outcomes (ε-greedy hill-climb or Thompson sampling), gated by a real success signal.
- **History compaction**, context-budget eviction, and model routing (cheap-model-first, advisor+
  executor) for long tasks.
- A **budget-fixture CI loop** that gates skeleton-size regressions against committed token ceilings.

**Two modes.** By default Lavoisier is **efficiency-first** — lean context, caching, minimal
round-trips. When you have a real test gate, opt into **accuracy-mode** (`--verify-cmd <tests>
--require-edit --verify-and-fix`): the agent iterates until the tests pass. In the measured
head-to-head this matches or beats the comparison agent on task completion *while costing less per
completed task* — see [`bench/README.md`](bench/README.md) (cost + reproducible correctness via
`bench/verify.zsh`). Tuner internals: [`ATO.md`](ATO.md).

## Architecture

A Cargo workspace, trait-segmented so the agent core never depends on a wire protocol or a frontend.
The keystone is `lvz-protocol`; dependencies point inward only. See [`ARCHITECTURE.md`](ARCHITECTURE.md)
for the crate map, the invariants, and the key design decisions.

## Install

The crate is `lavoisier`; the installed command is **`lav`**.

```sh
cargo binstall lavoisier   # prebuilt binary, no toolchain/protoc needed
cargo install lavoisier    # from source (needs protoc: brew install protobuf)

# Opt-in Matrix end-to-end encryption (Olm/Megolm); needs Rust >= 1.93:
cargo install lavoisier --features e2ee
```

## Quickstart (from source)

Requires a recent Rust toolchain (**edition 2021, MSRV 1.88**) and **`protoc`**
(`brew install protobuf`) — `lvz-xai`'s build compiles the vendored xAI protos.

```sh
cargo build

# One streaming turn (no tools). xAI uses gRPC by default (XAI_TRANSPORT=grpc):
XAI_API_KEY=…       cargo run -p lavoisier -- "explain a monad in one sentence"
ANTHROPIC_API_KEY=… cargo run -p lavoisier -- --provider anthropic "…"

# The multi-step agent with filesystem + shell + context tools:
XAI_API_KEY=… cargo run -p lavoisier -- --agent "add a doc comment to the add() fn in src/lib.rs"

# Serve the shared agent as an HTTP/WebSocket gateway (+ in-memory session continuity):
XAI_API_KEY=… cargo run -p lavoisier -- --serve 127.0.0.1:8080
# POST /v1/turns and each GET /v1/ws text frame take the same JSON body.
# A body with no usable sender is granted no tools. allowed_tools can only narrow.
# { "session": "!room:server", "input": "text", "sender": "@user:server", "allowed_tools": ["read_file"] }

# Run scheduled agent turns (in-process cron, UTC) — standalone or alongside --serve/--serve-matrix:
XAI_API_KEY=… cargo run -p lavoisier -- --cron "*/30 9-17 * * 1-5 summarise new CI failures"

# Chat gateways: Matrix (one room per session) and Slack (Socket Mode, one channel/thread per session):
ANTHROPIC_API_KEY=… cargo run -p lavoisier -- --serve-matrix
ANTHROPIC_API_KEY=… cargo run -p lavoisier -- --serve-slack
```

**HTTP and WebSocket turns.** `POST /v1/turns` (SSE) and each text frame on `GET /v1/ws` take the same JSON body:

```json
{ "session": "!room:server", "input": "text", "sender": "@user:server", "allowed_tools": ["read_file"] }
```

`session` defaults to `"default"` and is the room key for the tool policy. `sender` is the principal the caller attributes the turn to. Absent, null, empty, whitespace-only, or longer than 255 bytes means there is no sender context, and the turn is granted no tools. `allowed_tools`, when present, can only narrow the server policy: an empty list grants nothing, and names the policy did not allow are dropped. The gateway always sets an allowlist on the turn, so an HTTP or WebSocket turn never runs with the agent's full tool set. The policy is `[gateway.matrix_room_tools]` and `[gateway.matrix_user_tools]`, read for `--serve` as well as `--serve-matrix`. A room and member those maps do not constrain is granted no tools on this path.

Gateways compose: `--serve`, `--serve-matrix`, `--serve-slack`, and `--cron`/`--cron-file` all drive
**one** shared agent and run concurrently in the same process, so a single low-resource host can
answer HTTP/Matrix/Slack requests *and* fire scheduled jobs. Every gateway — cron included — drives
the full tool-using agent loop, so scheduled jobs can read, edit, and run commands just like an
interactive turn. Each cron job keeps a fixed session, so it accrues memory across fires (like the
Matrix per-room / Slack per-channel sessions). A failed fire (a rejected submit or a mid-turn stream
error) can be **retried**: `--cron-retry-max N` + `--cron-retry-wait SECS` set global defaults, and a
`--cron-file` job may override either per-job (`"retry_max"`/`"retry_wait"`); the next scheduled slot
is recomputed only after retries finish, so a retry never double-fires the following slot.

**Schedules (Matrix).** Where `--cron` fires a *prompt* into stderr, `--schedule-file` runs jobs
**inside the Matrix gateway** and reports each outcome to a room. A job is either a **direct tool
call** — which runs *unconditionally*, with no model round-trip and so no tokens — or a prompt turn:

```jsonc
[
  // Deterministic: the tool always runs. Retries twice, 60s apart, on a non-zero exit.
  {"id":"disk","schedule":"0 9 * * *","room":"!ops:example.org",
   "tool":"shell","args":{"command":"df -h"},"retry_max":2,"retry_wait":60},
  // Model-driven: fires an agent turn, which may chain tools.
  {"id":"build","schedule":"*/15 * * * *","prompt":"check the build and summarise failures"},
  // Logs only: the tool still runs; nothing is posted to Matrix. `room` may be omitted.
  {"id":"insomnia","schedule":"*/15 * * * *","tool":"server_wake","args":{},"silent":true}
]
```

```sh
ANTHROPIC_API_KEY=… cargo run -p lavoisier -- --serve-matrix \
  --schedule-file jobs.json --schedule-room '!ops:example.org'
```

Every fire posts a result (`✅ \`disk\` · …`); failures are louder, carrying the error plus the retry
countdown or a give-up notice. Reports are **addressable**: the bot registers `schedule_list`,
`schedule_status`, and `schedule_run` as tools, so you can ask *"how's the disk job doing?"* or
*"run it again"* in plain language — and because each report is one of the bot's own messages,
**replying to one re-engages it** under the usual mention/reply gate. Retry semantics match cron
(global `--schedule-retry-max`/`--schedule-retry-wait`, per-job overridable, next slot recomputed
once the chain resolves); job state is in-memory, so history resets on restart.

A room is a bad log, so the chat report is only ever a summary — the **full account goes to stderr**
on every fire: untruncated output, duration, attempt, tools used, and (for prompt jobs) token usage.

```
lavoisier[schedule]: greet fired ok in 5ms (attempt 1) tools=[shell]
--- output (53 bytes) ---
exit=0
--- stdout ---
scheduled-hello

lavoisier[schedule]: build FAILED in 8123ms (attempt 2/3) tools=[shell, read_file] usage=[in 4210 / out 388 / cache_read 2048]
--- error ---
stream error: provider error: 503 upstream unavailable
```

**Persona / priorities.** Point `--persona <PATH>` at a file (or drop a `PERSONA.md` in the working
dir) to give a long-running gateway a stable identity and standing instructions: it's layered above
the operating system-prompt and rides in the cached prefix, so it costs almost nothing per turn.

**Matrix auth & identity.** The Matrix gateway authenticates with either an **access token**
(`MATRIX_ACCESS_TOKEN` — identity resolved via `whoami`, no login) or **password**
(`MATRIX_USER` + `MATRIX_PASSWORD`). Set `MATRIX_STATE_DIR` to persist the session (token + device
id) and keep a **stable device identity across restarts** — a prerequisite for durable E2EE. Restrict
who can drive the bot with `MATRIX_ALLOWED_USERS` (or `[gateway] matrix_allowed_users`).

**Lattice Phase 4 Port.** The same gateway can dial the in-cluster wasmCloud homeserver instead of
the ECS one. Set `MATRIX_HOMESERVER=http://matrix-cs.wasmcloud.svc.cluster.local:80`,
`MATRIX_HTTP_HOST=matrix-cs.wasmcloud.svc` (the `Host` header), and
`MATRIX_SERVER_NAME=davidlee18.dev`, with a `@localpart:davidlee18.dev` user and a pinned
`MATRIX_DEVICE_ID`. Gate G4 is `lav --matrix-probe` (send, then `/sync` read-back) and does not
start the agent. `MATRIX_PROBE_ROOM` is optional: unset, or a send refused with `M_FORBIDDEN` /
`not in room`, creates a room and sends there (matrix-cs has no join). Lattice `MATRIX_REGISTER`
requires `MATRIX_REGISTRATION_TOKEN`
(`m.login.registration_token`). The state directory must not be the ECS volume `fs-0966896c7d24d7b20`. Contract,
image pin, and hold-apply notes: [`docs/PHASE4-PORT.md`](docs/PHASE4-PORT.md). The spider42 path is
unchanged when those variables are unset.

**Matrix access control & tool permissions.** Three layers, all opt-in and applied uniformly to
plaintext and encrypted rooms:
- **Allowed rooms** — `MATRIX_ALLOWED_ROOMS` (or `[gateway] matrix_allowed_rooms`) limits the rooms
  the bot acts in. Combined with the sender allowlist as a **conjunction**: a turn runs only if the
  sender is allowed *and* the room is allowed — so an allowed user is answered only inside allowed rooms.
- **Per-room / per-member tool permissions** — `[gateway.matrix_room_tools]` maps a room to the tools
  permitted there, and `[gateway.matrix_user_tools]` maps a member to the tools permitted to them
  (config-file only; richer than env can express cleanly). A room absent from the room map is
  unconstrained. When `matrix_user_tools` is non-empty, a sender absent from it is granted **no
  tools** (fail closed) — nothing is advertised or callable, including in a room with no room entry.
  When that map is empty or omitted, members stay unconstrained and only the room map applies. A
  listed member's effective set is the **intersection** when the room is also listed (a tool must be
  allowed by the room *and* the member), otherwise that member's own set. Enforced in the agent core
  per turn, so a disallowed tool is neither advertised to the model nor runnable. Scheduled jobs do
  not consult the member map: a tool job runs through the registry, and a prompt job has no sender.
  The same two maps govern `POST /v1/turns` and `GET /v1/ws` (`--serve` reads them even when
  `--serve-matrix` is off). On that path the grant fails closed: a body with no usable `sender`
  gets no tools, and a room and member the maps do not constrain gets no tools rather than the
  full set. A request `allowed_tools` list can only narrow the grant. Provider-hosted tools are
  filtered by the same allowlist. Pair with allowed-rooms/-users for a deny-by-default perimeter.
- **Home room** — `MATRIX_HOME_ROOM` (or `[gateway] matrix_home_room`) names one room that receives a
  friendly "going offline" notice when the gateway is stopped (SIGTERM / Ctrl-C); the process then exits
  cleanly. The notice is localised (Korean when `--lang`/`LANG` is `KO_KR`, English otherwise).
- **Media ingest** — `--matrix-media-dir <DIR>` (or `MATRIX_MEDIA_DIR` / `[gateway] matrix_media_dir`)
  **enables** inbound image/file handling: when the bot is engaged by a message carrying a file, it
  downloads the bytes to `<DIR>` and appends the local path to the turn so a tool can act on it — the
  "bytes-to-tool" path (the model never sees the image, it just gets a path to hand to a tool, e.g. a
  custom upload tool). Unset ⇒ media messages are ignored, as before. Unencrypted rooms only for now
  (encrypted media, whose reference lives under `file` with decryption keys, isn't ingested yet).

A worked example — a deny-by-default perimeter where the bot answers only Alice and Bob, only in the
`!ops` and `!general` rooms, runs the shell only in `!ops`, treats `!general` as read-only, and limits
Bob to reads. The simple gates are env vars; the per-room/-member tool maps are config-file only:

```sh
# Perimeter: who + where. (env wins over the config file)
export MATRIX_ACCESS_TOKEN=…                        # bot identity (or MATRIX_USER + MATRIX_PASSWORD)
export MATRIX_ALLOWED_USERS="@alice:hs,@bob:hs"      # answer only these senders
export MATRIX_ALLOWED_ROOMS="!ops:hs,!general:hs"    # …and only in these rooms (AND'd with the above)
export MATRIX_HOME_ROOM="!ops:hs"                    # gets the friendly "going offline" notice on SIGTERM
ANTHROPIC_API_KEY=… lav --serve-matrix --config lavoisier.toml
```

```toml
# lavoisier.toml — per-room / per-member tool permissions (no env equivalent).
# A room absent from the room map is unconstrained. When matrix_user_tools is non-empty, a
# sender it does not name gets no tools. When that map is empty or omitted, only the room
# map applies. A listed member is the INTERSECTION of the two sets when both apply.
[gateway.matrix_room_tools]
"!ops:hs"     = ["shell", "read_file", "write_file", "str_replace"]
"!general:hs" = ["read_file", "read_files", "outline_file"]   # read-only room

[gateway.matrix_user_tools]
"@alice:hs" = ["shell", "read_file", "write_file", "str_replace"]
"@bob:hs"   = ["read_file", "read_files"]                     # bob: reads only
```

Resulting effective tool sets (room ∩ member):
- **Alice in `!ops`** → `shell, read_file, write_file, str_replace` (both sets agree — full power).
- **Alice in `!general`** → `read_file` only (the read-only room masks her write tools).
- **Bob in `!general`** → `read_file, read_files` (his reads, both permitted by the read-only room).
- **Bob in `!ops`** → `read_file` only (his reads intersected with the room, which omits `read_files`).
- **Anyone else, or any room outside the allowlist** → ignored entirely (no turn runs).

A disallowed tool is never even advertised to the model, so it can't be called — the gate is enforced
in the agent core, not just hidden in the prompt.

**Matrix engagement & feedback.** The Matrix bot is addressable rather than a firehose. In a **1:1 DM**
it answers everything; in a **group room** it engages only when you **@-mention it** or **reply to one
of its messages** (this is on top of any sender/room allowlist). When it does engage it gives live
feedback: it **reacts 👀** to your message, shows a **typing** indicator while it works, and posts a
short **notice for each tool call** as it runs them (e.g. `🔧 `read_file` · src/lib.rs`), so you can see
what it's doing before the answer arrives. When the turn finishes it **replaces the 👀 with ✅** (success)
or **❌** (the agent or the answer failed), so the reaction on your message tells you the outcome at a
glance. (These behaviours are Matrix-only; the Slack gateway answers `message`/`app_mention` as before.)

**Matrix encryption.** The Matrix gateway targets unencrypted rooms by default; build with
`--features e2ee` (needs Rust ≥ 1.93) for Olm/Megolm end-to-end encryption via `matrix-sdk-crypto`.
With `MATRIX_STATE_DIR` set, the crypto store is persisted to SQLite (`<dir>/crypto`,
optionally encrypted at rest with `MATRIX_CRYPTO_STORE_KEY`) so the bot keeps its keys and decrypts
existing rooms after a restart — no re-verification. The gateway **auto-accepts room invites** so you
can just invite the bot; disable with `--matrix-no-auto-join` or `[gateway] matrix_auto_join = false`.

**Slack.** The Slack gateway uses **Socket Mode** (no inbound port): a Slack app with an app-level
token (`SLACK_APP_TOKEN`, `xapp-…`) and a bot token (`SLACK_BOT_TOKEN`, `xoxb-…`). It answers
`message` and `app_mention` events, threads replies in threads, keys a session per channel (or
thread), and can be restricted with `SLACK_ALLOWED_USERS` (or `[gateway] slack_allowed_users`).

### Configuration file

For long-running deployments, a **TOML config** sets defaults for most flags so you don't pass a
long command line. `--config <PATH>` (or an auto-loaded `./lavoisier.toml`) is split into
`[provider]`, `[agent]`, `[memory]`, and `[gateway]` sections; **an explicit CLI flag or env var
always wins over the file**, which wins over the built-in default. Unknown keys are rejected.
See [`lavoisier.example.toml`](lavoisier.example.toml).

**Memory** is configured here. The in-memory session store is unbounded by default; `[memory]` can
cap it — `max_messages` (most-recent-N per session) and `max_sessions` (LRU eviction) — or switch to
a **durable file store** (`store = "file"`, `path = "..."`) so sessions survive restarts.

```toml
# lavoisier.toml
[provider]
provider = "anthropic"
[agent]
compact_after = 60000          # compact history past ~this many tokens
context_limit = 120000         # evict oldest tool output to fit
[memory]
store = "file"                 # durable; survives restarts
path  = "./.lavoisier/sessions"
max_messages = 200             # cap each session's transcript
[gateway]
serve = "0.0.0.0:8080"
api_keys = ["secret"]
```

### Flags

`--config <PATH>` (TOML defaults; see above) ·
`--agent` (tool loop) · `--serve <host:port>` (HTTP/WS gateway) · `--serve-matrix` (Matrix) ·
`--serve-slack` (Slack Socket Mode) · `--matrix-no-auto-join` (don't auto-accept Matrix invites) ·
`--cron "<min hour dom month dow> <prompt>"` (in-process scheduler, UTC; repeatable) ·
`--cron-file <path>` (JSON jobs: `[{"schedule","session"?,"prompt","retry_max"?,"retry_wait"?}]`) ·
`--cron-retry-max <N>` / `--cron-retry-wait <SECS>` (retry a failed cron fire; per-job overridable) ·
`--schedule-file <path>` (Matrix schedules: JSON jobs
`[{"id","schedule","room"?,"session"?,"tool"+"args"|"prompt","summarize"?,"silent"?,"retry_max"?,"retry_wait"?}]`;
requires `--serve-matrix`) · `--schedule-room <room>` (default report room) ·
`--schedule-retry-max <N>` / `--schedule-retry-wait <SECS>` (per-job overridable) ·
`--provider xai|anthropic|google|claude-cli` · `--model` · `--max-tokens` · `--system` ·
`--persona <PATH>` (persistent persona/priorities layered above the system prompt; defaults to
`./PERSONA.md` if present, `--no-persona` to disable) ·
`--thinking <low|high|dynamic|N>` (Gemini thinking effort) · `--budget` (total-task token ceiling).

Efficiency / cost levers: `--repo-skeleton <TOKENS>` (cache-aware repo-skeleton prefix) ·
`--summary-model` / `--compact-after` / `--context-limit` (compaction + eviction) ·
`--cheap-model` / `--escalate-after` (cheap-model-first) · `--advisor-model` (advisor+executor split).

Resilience: `--fallback <PROVIDER:MODEL>` (repeatable, ordered) sets a **fallback chain** — if the
primary model is unresponsive or errors *before streaming any output* for a round-trip (a connect
timeout, an open error, or a stall/error before the first token), the in-flight request is cancelled
and the agent transparently reroutes to the next model, so a slow or down provider doesn't hang the
turn. Cross-provider is first-class (each named provider needs its API key in the env). A failed
model is demoted by a **circuit breaker** (`--fallback-cooldown <SECONDS>`, default 60): it is
skipped from the start of subsequent turns for the cooldown — so a persistently-down provider isn't
re-tried every turn — then re-probed once it elapses (a probe success clears it, a failure re-trips
it). `--fallback-cooldown 0` re-probes every turn. Configurable via `[provider] fallback` /
`fallback_cooldown`. E.g. `--fallback anthropic:claude-sonnet-4-6 --fallback google:gemini-3-flash-preview`.

Legion (multi-model council): `--legion-debater <PROVIDER:MODEL>` (repeatable — pass two or more,
e.g. `--legion-debater anthropic:claude-opus-4-8 --legion-debater xai:grok-4`) makes those models
**argue the task out before the agent acts**: each drafts a position, they critique each other
(`--legion-rounds <N>`, default 1), and a judge (`--legion-judge <PROVIDER:MODEL>`, default the first
debater) synthesises one agreed plan that seeds the executor (deliberate-then-act). Cross-provider is
first-class; each named provider needs its API key in the env. Configurable via `[legion]`. Supersedes
`--advisor-model`; the debate itself is internal (see it with `--log-level 'lvz_legion=debug'`). The
council streams short progress notices per phase (`🧠 council convened…` → `🗣 critique round…` →
`⚖️ judge synthesising…`); these **localise** via `--lang <LOCALE>` (falls back to the `LANG` env var)
— `KO_KR` renders them in Korean, anything else keeps English.

A2A (Agent-to-Agent server): `--serve-a2a <ADDR>` exposes Lavoisier as a Google **A2A** agent — an
Agent Card at `/.well-known/agent-card.json` plus a JSON-RPC endpoint (`message/send`,
`message/stream` over SSE, `tasks/get`) so other agents can delegate tasks to it. Reuses `--api-key`
for auth; runs alongside the other gateways. Configurable via `[gateway] serve_a2a`.

ACP (Zed **Agent Client Protocol** agent — the *editor* protocol): `--acp` runs Lavoisier as an ACP
agent over **stdio** (JSON-RPC 2.0), so an ACP-capable editor (Zed, or Neovim via a bridge) launches
it as a subprocess and drives the full tool loop from its agent panel. It owns stdin/stdout for the
protocol (diagnostics stay on stderr); point your editor's agent command at `lav --acp`. Implements
`initialize`, `session/new`, `session/prompt` (streaming `session/update`s — message/thought chunks
and tool-call updates), and `session/cancel`. Configurable via `[gateway] acp`. (For agent-to-agent
interop — the role IBM/BeeAI's *Agent Communication Protocol* played before it folded into A2A — use
`--serve-a2a`.)

TUI (interactive inline terminal UI): `--tui` launches a scrollback-native REPL — the coding-agent
shell, modelled on Claude Code / Grok CLI — driving the same shared agent. It uses ratatui's *inline*
viewport (not fullscreen), so output flows into the terminal's normal scrollback while an input box,
status line, and footer stay pinned at the bottom. Assistant output is **markdown-rendered** (bold,
italic, code, headings, bordered fenced code blocks, and column-aligned tables); the **footer shows a token breakdown and an estimated USD
cost**. Slash commands `/help` `/model <name|reset>` `/session <id>` `/new` `/clear` `/quit` — `/model`
switches the model mid-session; `Ctrl-C` cancels a turn, `Ctrl-D` quits. **Tool approval** follows
Claude Code's default — read-only tools run unattended, mutating tools and shells prompt (the call's
full arguments are shown, then `y` allow once · `a` always · `n` deny); waive it with
`--tui-auto-approve`. Logs are routed to `$LVZ_LOG_FILE` (or suppressed) so they don't corrupt the
display. Configurable via `[gateway] tui`.

MCP (Model Context Protocol client): `--mcp-server <LABEL:TARGET>` (repeatable) connects to an
external MCP server and exposes **its** tools as Lavoisier tools, so the agent and every gateway gain
them. `TARGET` is either a command to spawn (stdio transport) or an `http(s)://` URL (Streamable
HTTP). Tools are namespaced `<label>_<tool>` so they never shadow the built-ins. E.g.
`--mcp-server 'fs: npx -y @modelcontextprotocol/server-filesystem .'`. Configurable via `[mcp] servers`.

The first model round of a turn that offers at least one tool sends `tool_choice=required`.
Later rounds in that turn send `auto`, so the model can still finish in prose. A round with no
tools advertised keeps the previous choice: the field is omitted for an empty grant, and the
live-ops summary round sends `none`.

xAI has **three transports**: `--provider xai` (`/chat/completions`), `xai-grpc` (native gRPC), and
`xai-responses` (the Responses API). Provider-run tools exist **only** on `xai-responses` — Live
Search on `/chat/completions` has been 410 Gone since 2026-01-12. On `xai-responses`,
`max_output_tokens` counts reasoning tokens as well as visible text. Grok 3 and Grok 4 requests
add an 8192-token reserve to the configured `--max-tokens` so reasoning cannot spend the whole
cap before a tool call. `--budget` (cost-weighted, output at ~5x) remains the spend ceiling.

Provider-run (server-side) tools: `--server-tools <NAMES>` (comma-separated, repeatable) —
`web_search` · `web_fetch` · `code_execution` · `x_search` · `collections_search` · `url_context`.
The **provider** executes these and returns results inline, so they cost no tool-loop round-trip.
None are on by default: they bill extra and each is provider-specific. The flag takes names only,
each with its defaults; `[[provider.server_tools]]` in the config file is where the domain/handle/date
filters go, and a non-empty flag wins over the file wholesale. Each tool is checked against the
chosen provider's declared capabilities, so a tool it does not support **fails the turn** rather than
being silently dropped — `x_search` is xAI-only, `url_context` Gemini-only, `web_fetch` Anthropic-only.

ATO: `--tune` (ε-greedy) or `--tune-bayes` (Thompson sampling) · `--verify-cmd <cmd>` (real
success gate, e.g. `cargo test`) · `--tune-state <path>` (persist learned profiles) · `--tune-decay`
· `--telemetry` (per-task token/cost summary to stderr).

Accuracy levers (opt-in — Lavoisier is efficient by default, so these trade cost for completion and
are **off** unless asked for): `--require-edit` (don't let an edit task finish having changed nothing)
· `--verify-and-fix` (when finishing, if `--verify-cmd` fails, feed the failure back and keep fixing,
bounded — best with a real test gate).

Truncation recovery is **on** unless `--no-truncation-retry` or `--no-required-tool-retry` (or
`[agent] truncation_retry = false` / `required_tool_retry = false`). `--truncation-retry` re-asks a
round that ends incomplete (`max_output_tokens`, `max_time_limit`, or `max_prompt_tokens`) or at
max tokens with no tool call, doubling the output budget, at most twice and never above 16384.
`--required-tool-retry` applies when that round was `tool_choice=required`: drop the prose, append
one nudge for exactly one tool call, and re-ask once; on xAI Responses, cancel the stream at the
first `message` item before any function call and spend that same retry immediately — the re-ask is
not cancelled early. When both are on, that same re-ask also doubles the budget. A round that is
still incomplete after the retries surfaces `response incomplete: The reply was cut off
before a tool call. Please try again.` The leading `response incomplete` is the marker the
Matrix notice classifier matches. The budget and token counts stay in the log.

The first round still sends `tool_choice=required`. A destructive call (`obs_streaming` stop,
`server_broadcast` stop, or any tool whose `requires_confirmation` is true) is not executed in
the turn that asks. The model can call the built-in `request_confirmation` tool to record the
target without acting; the room is asked about that target. The action runs on a later turn
only after the user affirms that exact call. Scheduled and already-confirmed origins are exempt.

Gateway: `--api-key <KEY>` (repeatable) · `--rate-limit <N per 60s>`.

Logging: operator diagnostics are structured `tracing` events on **stderr**. `--log-level <FILTER>`
(env `LVZ_LOG_LEVEL`, or `[log] level`) retunes them; the value is a `RUST_LOG`-style filter, so it
takes a bare level (`info`, `debug`) or per-target directives
(`--log-level 'lvz_gw_matrix=debug,warn'`). The **default is our own crates at `info` and everything
else at `warn`** — which keeps the gateway/scheduler output printing as it always has, while the
scoping stops `tracing` (a facade shared with tonic/hyper/h2/axum) from dragging dependency chatter
into view. Go quieter with `--log-level warn`, louder with `debug`, or target one subsystem. A
malformed filter is reported and the default is used, so a typo can't silence a running daemon.

Note the CLI's own interface — the streamed `[tool]` / `[usage]` / `[done]` rendering and the
`--telemetry` summary — is **not** routed through logging: it's product output, so it always prints
and no log filter can suppress it.

Env: `XAI_API_KEY` / `XAI_TRANSPORT=grpc|http` (default `grpc`) / `XAI_GRPC_ENDPOINT` /
`XAI_BASE_URL` · `ANTHROPIC_API_KEY` / `ANTHROPIC_BASE_URL` · `GOOGLE_API_KEY` (or `GEMINI_API_KEY`)
/ `GOOGLE_THINKING` · Matrix: `MATRIX_HOMESERVER` / `MATRIX_ACCESS_TOKEN` /
`MATRIX_USER` / `MATRIX_PASSWORD` / `MATRIX_DEVICE_ID` / `MATRIX_STATE_DIR` /
`MATRIX_CRYPTO_STORE_KEY` / `MATRIX_ALLOWED_USERS` / `MATRIX_ALLOWED_ROOMS` / `MATRIX_HOME_ROOM` /
`MATRIX_MEDIA_DIR` · Lattice Port: `MATRIX_HTTP_HOST` / `MATRIX_SERVER_NAME` /
`MATRIX_REGISTER` / `MATRIX_REGISTRATION_TOKEN` / `MATRIX_PROBE_ROOM` / `MATRIX_PROBE_BODY` ·
Slack: `SLACK_APP_TOKEN` / `SLACK_BOT_TOKEN` /
`SLACK_ALLOWED_USERS` · `LVZ_PROVIDER` / `LVZ_MODEL` / `LVZ_API_KEYS` / `LVZ_RATE_LIMIT` /
`LVZ_SERVE_ADDR` / `LVZ_LOG_LEVEL`.

## Custom (private) tools

Tools are compiled-in Rust (no dynamic plugins), so your own tools are just Rust code — and they
can stay **private**: depend on the published `lavoisier` crate as a library and inject your tools,
without forking or touching the public repo.

```rust
// your-private-crate/src/main.rs   (private repo; never published)
use std::sync::Arc;
use async_trait::async_trait;
use lavoisier::{Tool, ToolError, ToolOutput};   // tool types re-exported by lavoisier
use serde_json::{json, Value};

struct QueryDb;
#[async_trait]
impl Tool for QueryDb {
    fn name(&self) -> &str { "query_db" }
    fn description(&self) -> &str { "Run a read-only SQL query." }
    fn schema(&self) -> Value {
        json!({"type":"object","properties":{"sql":{"type":"string"}},"required":["sql"]})
    }
    async fn invoke(&self, args: Value) -> Result<ToolOutput, ToolError> {
        let sql = args["sql"].as_str().ok_or_else(|| ToolError::InvalidArgs("sql".into()))?;
        Ok(ToolOutput::ok(format!("ran: {sql}")))   // .changed(true) only if it mutates the workspace
    }
}

fn main() -> std::process::ExitCode {
    lavoisier::main_with(vec![Arc::new(QueryDb)])    // your tools, plus all the built-ins
}
```

```toml
# your-private-crate/Cargo.toml
[dependencies]
lavoisier   = "0.4"
async-trait = "0.1"
serde_json  = "1"
```

Your binary then behaves exactly like `lav` — same flags, config, and gateways (HTTP/Matrix/Slack/cron,
E2EE, persona) — with your tools additionally available to the agent. A ready-to-copy template is in
[`examples/private-tools/`](examples/private-tools). (`main_with` builds the tokio runtime for you;
use `run_with` if you manage your own.)

## Deployment

Container + Terraform IaC for the HTTP gateway on **AWS Fargate (arm64, us-west-2)** ship in
[`infra/`](infra/) (Podman, not Docker; secrets via AWS Secrets Manager). See
[`infra/README.md`](infra/README.md) for the runbook.

```sh
podman build --platform linux/arm64 -f Containerfile -t lavoisier:dev .
./infra/scripts/build-and-push.zsh dev   # push to ECR
./infra/scripts/deploy.zsh               # terraform apply
```

## Development

```sh
cargo test                                               # all tests (125+)
cargo clippy --all-targets                               # lints (kept zero-warning)
cargo fmt --check                                        # formatting
cargo test -p lvz-context --test budget -- --nocapture   # token-budget trend line (§6.5)
```

## License

MIT — see [`LICENSE`](LICENSE).
