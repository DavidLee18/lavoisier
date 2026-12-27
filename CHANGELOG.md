# Changelog

Notable changes to Lavoisier. Older release notes are in the git history and in
[`PUBLISHING.md`](PUBLISHING.md).

## [0.19.6] - 2026-12-27

Versions: `lavoisier` 0.19.5 → 0.19.6, `lvz-schedule` 0.5.1 → 0.6.0, `lvz-gw-http` 0.3.0 → 0.4.0, `lvz-gw-cron` 0.5.1 → 0.6.0, `lvz-gw-matrix` 0.8.1 → 0.9.0. Other crates stay at their published versions. Not tagged or published from this change.

### Silent scheduled tool jobs (#86)

- A `--schedule-file` tool job may set `"silent": true` (default `false`). The tool still runs, retries still apply, and every fire is logged. The Matrix gateway does not post the waiting line, success, retry, or failure. `POST /v1/jobs/{id}` sets `silent` on the report so an external clock can skip Matrix as well.
- `"silent": true` with `prompt` or `summarize` is rejected at load: those paths invoke a model. `room` stays optional and may be omitted or present; it is not used for posting when the job is silent.
- `lvz-schedule` takes a minor bump because public `ScheduleJob`, `FireReport`, and `AttemptReport` gain `silent`, and `ScheduleConfigError` gains `SilentPrompt` and `SilentSummarize`. `JobSpec` is private. `lvz-gw-http` takes a minor bump because public `JobReport` gains `silent`. `lvz-gw-cron` and `lvz-gw-matrix` take minor bumps because their `^0.5.1` requirement does not resolve `lvz-schedule` 0.6.0, and each exposes a type from that crate (`CronSchedule` / `ScheduleRegistry`). `lavoisier` is the binary that depends on all four; the workspace requirements move with them. Publish order: `lvz-gw-http`, `lvz-schedule`, `lvz-gw-cron`, `lvz-gw-matrix`, then `lavoisier`.

## [0.19.5] - 2026-12-15

Versions: `lavoisier` 0.19.4 → 0.19.5, `lvz-agent` 0.2.1 → 0.3.0, `lvz-memory` 0.4.0 → 0.5.0. `lvz-protocol` stays 0.2.1 (comment only). Other crates stay at their published versions. Not tagged or published from this change.

### Request confirmation loop (#82)

- `obs_streaming` stop, `server_broadcast` stop, and any tool whose `requires_confirmation` is true do not run in the turn that asks. The turn ends. The same arguments run only on a later turn after the user agrees.
- The first round still forces a tool call. `request_confirmation` records the named tool and the room is asked about that tool, not about `request_confirmation`. One later affirmative runs those exact arguments. Calling `request_confirmation` again after that affirmative runs the pending call instead of asking once more. A decline on that same call (`no`, `아니`, `아니요`) clears the pending row, so a later Yes does not run it until a new confirmation is asked and affirmed on a later turn.
- A `server_broadcast` stop with no recorded confirmation does not run. "이미 확인했어, 종료해" is not an affirmation. The agent holds the stop; it does not depend on `LVZ_CONFIRM_GATE` or on `lvz-extra-tools` implementing `requires_confirmation`.
- Schedule, job, and already-confirmed origins are not held. `lvz-extra-tools` does not need a change for `obs_streaming` stop or `server_broadcast` stop. Other destructive tools should implement `Tool::requires_confirmation`.
- `lvz-agent` takes a minor bump because public `hold_or_record` now returns `Option<Hold>`. `lvz-memory` takes a minor bump because `SessionAgent::new` exposes `Agent` and its `^0.2.1` requirement does not resolve 0.3.0. `lavoisier` is the binary that depends on both; the workspace requirements move with them. `lvz-protocol` is unchanged. Publish order: `lvz-agent`, `lvz-memory`, then `lavoisier`.

## [0.19.4] - 2026-12-12

Versions: `lavoisier` 0.19.3 → 0.19.4, `lvz-protocol` 0.2.0 → 0.2.1, `lvz-tools` 0.2.0 → 0.2.1, `lvz-xai` 0.1.5 → 0.1.6, `lvz-agent` 0.2.0 → 0.2.1. Not tagged or published from this change.

### Truncation on reasoning models

- grok-3 / grok-4 count reasoning tokens inside `max_output_tokens`. A 2048 cap (the CLI default) can finish `response.incomplete` with reason `max_output_tokens` before any tool call. The Responses adapter adds 8192 tokens on top of the requested budget for those models. grok-2 keeps the requested cap.
- `response.incomplete` keeps `incomplete_details.reason` (`max_output_tokens`, `max_time_limit`, or `max_prompt_tokens`) on the stop label.
- `lav` turns truncation retry and the required-tool nudge on. `--no-truncation-retry`, `--no-required-tool-retry`, or `[agent] truncation_retry` / `required_tool_retry = false` turn them off. `AgentConfig::default()` still leaves both off.
- When the retries are spent, the room gets "response incomplete: The reply was cut off before a tool call. Please try again." The leading `response incomplete` is the marker the Matrix notice classifier matches for `OutputTruncated`. The budget and token counts stay in the log.

### Confirm, then act

- `obs_streaming` stop (and any tool whose `requires_confirmation` is true) does not run in the turn that asks. The turn ends. The same arguments run only on a later turn after the user agrees.
- The first round still forces a tool call. `request_confirmation` is the call that asks without acting. A model that calls the destructive tool while asking is refused.
- Schedule, job, and already-confirmed origins are not held. `lvz-extra-tools` does not need a change for `obs_streaming` stop. Other destructive tools should implement `Tool::requires_confirmation`.
- The two-person confirm marker (`ConfirmedCall.args_hash`) is SHA3-384 hex of the canonical arguments (96 characters). It was the first 8 bytes of SHA-256. Anything that recomputes the hash, including extra-tools reading `confirmed_call`, must use SHA3-384.

The root workspace pins at the start of this stack were `lvz-tools` 0.1.3 and `lvz-memory` 0.3.3, the versions crates.io already served. Later notes below record the 0.18.17–0.18.20 bumps on main.

## [0.19.3] - 2026-12-09

Versions: `lavoisier` 0.19.1 → 0.19.3, `lvz-gw-http` 0.2.1 → 0.3.0. `lavoisier` 0.19.2 is not on crates.io and has no git tag. Other crates stay at their published versions. Not tagged or published from this change.

### Job report JPEG (#77)

- `POST /v1/jobs/{id}` may include `image` on a terminal report: `filename`, `media_type`, and `data_base64` for the first JPEG the attempt returned (`image/jpeg` or `image/jpg`). The field is omitted when there is no JPEG, and a stored report that lacks it still deserializes. `images` remains the count of every admitted image.
- A base64 payload longer than `MAX_TOOL_IMAGE_BASE64` (5 MiB) is `ReportImageError::TooLarge`. The bytes are not sliced; that attempt ends as `event: error`.
- `lvz-gw-http` takes a minor bump because `JobReport` gains a public field. `lavoisier` is the only crate that depends on it; the workspace requirement moves to `0.3.0`. Since `v0.19.1`, no other crate's source changed. Publish order: `lvz-gw-http`, then `lavoisier`.

## [0.19.1] - 2026-12-02

Versions: `lavoisier` 0.19.0 → 0.19.1, `lvz-gw-http` 0.2.0 → 0.2.1, `lvz-schedule` 0.5.0 → 0.5.1, `lvz-gw-cron` 0.5.0 → 0.5.1, `lvz-gw-matrix` 0.8.0 → 0.8.1. Other crates stay at their 0.19.0 versions. Not tagged or published from this change.

### Jobs SSE hang (#73)

- `POST /v1/jobs/{id}` ends the SSE body when the attempt passes `--jobs-timeout` (default 1800s). The runner's timer no longer starts a summary turn after that cap, and the HTTP stream has its own deadline so a tool that never returns still produces a terminal `event: error`. The attempt task is aborted at that deadline. A task parked on an await is dropped; a blocking syscall keeps its worker until the call returns, and the stream still ends because the deadline is on the connection task.
- Persisting an attempt locked the in-memory job map and then locked it again. `std::sync::Mutex` is not reentrant, so that pinned the worker before any response byte. On the current-thread runtime nothing else could run, including `GET /health`. The write now happens after the guard is dropped.
- `GatewayConfig::with_jobs_timeout` is additive; leaving it unset keeps 1800s. `lvz-gw-cron` and `lvz-gw-matrix` take a patch bump because they depend on `lvz-schedule`, and the workspace pins move to the new versions.

### Toolchain (#72)

- CI, the release workflow, and the image builder take Rust 1.100.1 from `rust-toolchain.toml`. No crate API change.

## [0.19.0] - 2026-11-26

Versions: `lavoisier` 0.19.0, `lvz-protocol` 0.2.0, `lvz-xai` 0.1.5, `lvz-anthropic` 0.2.0, `lvz-claude-cli` 0.3.0, `lvz-google` 0.3.0, `lvz-gw-a2a` 0.2.0, `lvz-gw-acp` 0.3.0, `lvz-gw-http` 0.2.0, `lvz-gw-slack` 0.3.0, `lvz-gw-tui` 0.2.0, `lvz-legion` 0.2.0, `lvz-mcp` 0.2.0, `lvz-tools` 0.2.0, `lvz-agent` 0.2.0, `lvz-memory` 0.4.0, `lvz-schedule` 0.5.0, `lvz-gw-cron` 0.5.0, `lvz-gw-matrix` 0.8.0, `lvz-tune` 0.3.0. Not published from this change.

Published dependents whose crates.io requirements still named the pre-0.19 ranges, minor-bumped because the public API exposes a type from a bumped crate: `lvz-anthropic` 0.1.3 → 0.2.0, `lvz-claude-cli` 0.2.0 → 0.3.0, `lvz-google` 0.2.1 → 0.3.0, `lvz-gw-a2a` 0.1.1 → 0.2.0, `lvz-gw-acp` 0.2.2 → 0.3.0, `lvz-gw-slack` 0.2.2 → 0.3.0, `lvz-gw-tui` 0.1.2 → 0.2.0 (`Event::ConfirmRequired`), `lvz-legion` 0.1.5 → 0.2.0, `lvz-mcp` 0.1.1 → 0.2.0, `lvz-gw-cron` 0.4.3 → 0.5.0, `lvz-gw-matrix` 0.7.7 → 0.8.0, `lvz-tune` 0.2.0 → 0.3.0. `lvz-xai` 0.1.5 was never published. `lvz-context` 0.2.0 and `lvz-buildlog` 0.1.0 are unchanged.

### Confirm gate

- `[confirm]` with no rules leaves tool calls unchanged. A listed rule holds a chat-origin call, stores it, and emits SSE `confirm_required`. `Origin::Schedule` is exempt.
- `POST /v1/confirm` checks the code, room, sequence, and that the confirmer is a different member who may use the tool. On success the stored call runs and a short model turn phrases the result. If that turn fails, the raw tool output is the response.
- `when_live` treats a missing probe and `Unknown` as live. `set_live_probe` registers the probe.

### Staged trace

- `[trace] enabled` defaults false. When it is on, each turn and job writes one JSON record under `<memory path>/{hex}.trace/`. The transcript file is unchanged.
- Argument values whose keys contain `pass`, `secret`, `token`, `key`, `otp`, or `auth` are stored as `<redacted>`. Strings are capped at 512 characters. Images are stored as media type, byte length, and the first 8 hex characters of the sha256.
- `lav --trace <session> [--trace-last N]` prints the records. `GET /v1/sessions/{session}/trace?last=N` does the same when the flag is on. The store keeps 200 records per session.

### Async scheduled attempts

- `POST /v1/jobs/{id}` with `Prefer: respond-async` returns `202` and `{attempt, status_url}`. `GET /v1/jobs/{id}/attempts/{key}` answers `running`, `done`, `failed`, or `lost` without holding the connection. `DELETE` cancels that attempt's work token.
- Without the header the SSE stream is unchanged.
- When `--serve-jobs` is on, attempts are written under `<memory path>/attempts`. A `running` row read at startup is `lost`.

### Detached turns

- `[jobs] detached` defaults false. When it is on, a turn returns while jobs are still running. Those jobs are children of a per-session token, so dropping the turn does not cancel them. `[jobs] user_tools` cancel still does. The session store holds one permit per session for the whole turn, so two turns cannot save over each other.
- A finished job starts a continuation turn. If that turn fails, the raw completion text is what gets stored. `GET /v1/outbox` streams `{seq, session, kind, text, images}` and resumes from `Last-Event-ID`. `POST /v1/outbox/ack` drops one item. Files live in `outbox/{seq}.json`.

### Cancel

- A job row holds the cancel token the worker is given. `POST /v1/jobs/{id}` installs that token for the attempt and cancels it when the attempt times out. Direct schedule tool calls and prompt turns are `Origin::Schedule`.
- `[jobs] user_tools` (default false) registers `jobs_list` and `job_cancel`. Cancel is limited to the caller's session. A scheduled job answers `예약 작업은 취소할 수 없습니다`. An unknown id is `JobError::Unknown`.
- `[jobs] cancel_command` (default false) handles `<job> 취소해줘` before the model, on a chat-origin turn. `<job>` is an exact id, then a Korean alias (`빌드`, `켜기`, `부팅`, `끄기`, `종료`, `방송 시작`, `방송 중지`, `방송 종료`). A tool name does not match. Zero or several matches list the running jobs and cancel nothing. A short model turn phrases the result; if that call fails, the raw notice is the reply.

### Durable jobs

- The job file is version 2 and still reads version 1. A write goes to a unique temp file, is fsynced, renamed, and the parent directory is fsynced, off the job-table lock. Object mounts write the final path instead. A terminal row stays until `drain_ready` delivers it. A tool that cannot survive a restart becomes `JobError::Interrupted` with the last progress step (`unknown` when none was stored). A recovered `run_build` keeps the timeout it was accepted with.
- `[jobs] recover_on_signal` defaults false, which keeps today's boot recovery. When it is true, `POST /v1/admin/recover` with `{lease_generation}` adopts the rows. The same generation returns `already_recovered`. A different generation returns 409 `stale_lease`. `[memory] fs` defaults to `local`.

### Turn context and work errors

- `TurnRequest.context` carries the gateway's trusted sender, room, event id, sequence, and raw text. `Origin` is `Chat`, `Schedule`, or `Cli`, installed as a task-local for the turn. `POST /v1/turns` accepts an optional `context` object and ignores unknown fields.
- `JobError::Interrupted` and `JobError::Lost`, plus `WorkError` / `WorkLease`, are the typed contract for cancellable background work. Nothing calls them yet.

### HTTP tool policy

- `tools_for` / `effective_tools` live in `lvz-protocol` and are re-exported by `lvz-tools`. The Matrix gateway and `POST /v1/turns` call that one function. The HTTP gateway does not depend on `lvz-tools`, so it does not pull the context engine in.
- When `[gateway.matrix_room_tools]` or `matrix_user_tools` is non-empty, `/v1/turns` always applies them. A turn with `context` gets that grant. A turn without `context` gets no tools. Empty maps leave the full registry. `POST /v1/jobs/{id}` is unchanged.
- After merging main, `/v1/turns` follows the 0.18.18 rule: `ToolPolicy::closed_tools_for` always sets a concrete allowlist, an empty policy grants no tools, and `sender` is the principal. `context` is still attached. Matrix `tools_for` is unchanged (`None` means the full catalogue).

`lvz-tools` 0.1.2 → 0.1.3. `lvz-memory` 0.3.2 → 0.3.3.

## [0.18.20] — 2026-11-29

### Abort a required Responses round on the first message item (HOLD APPLY)

- With `--required-tool-retry` / `[agent] required_tool_retry` already on, an xAI Responses
  round sent with `tool_choice=required` is cancelled as soon as the stream yields a
  `message` output item (`response.output_item.added`, or the first `output_text.delta` if
  that frame arrives first) before any `function_call`. The SSE body is dropped. The partial
  message is not shown and not stored. The existing one-shot nudge re-asks immediately, still
  with `tool_choice=required`, and that re-ask counts against `MAX_REQUIRED_TOOL_RETRIES`.
- `reasoning` items do not cancel the round. A `function_call` that arrives first is left
  alone, including a message that follows it.
- The re-ask is not armed. If it also starts with a message, the stream runs to completion
  and the existing end-of-round rules apply: no second nudge, no loop. After the nudge is
  spent, truncation retry (when that flag is also on) is unchanged.
- No new flag. The early cancel is the same retry, moved earlier, so the default stays off
  and a stream is not cancelled unless required-tool retry is already enabled. The arming bit
  on the internal request is not sent on the xAI wire.
- An `info` line records `round`, `reason=message_before_tool`, `elapsed_ms`, and
  `output_tokens` when the provider had already reported usage. It does not include message
  text.
- These crate versions are **not tagged or published** by this PR.

`lavoisier` 0.18.19 → 0.18.20. `lvz-protocol` 0.1.11 → 0.1.12. `lvz-xai` 0.1.4 → 0.1.5.
`lvz-agent` 0.1.18 → 0.1.19. Not tagged or published in this change.

## [0.18.19] — 2026-11-29

### Required first round, and a nudge when that round ends with no tool call (HOLD APPLY)

- The first model round of every turn that advertises at least one tool sends
  `tool_choice=required`. Later rounds in the turn stay `tool_choice=auto`, so a prose answer
  is still possible. A round with no advertised tools keeps today's choice: the field is
  omitted for an empty grant, and the live-ops summary round still sends `none`. This is
  always on. Live-ops still caps tool-capable calls at `MAX_LIVE_OPS_ROUNDS` and then
  summarises. A re-asked truncated round does not advance that count.
- New, off by default: `--required-tool-retry` / `[agent] required_tool_retry = true`. When a
  round whose tool choice was `required` ends `incomplete` or at `max_tokens` with no tool
  call, the truncated prose is dropped (never shown, not stored), one user nudge asks for
  exactly one tool call, and the same round is asked again at the same budget with
  `tool_choice=required`. At most once per turn (`MAX_REQUIRED_TOOL_RETRIES`).
- Precedence with `--truncation-retry`: the nudge runs first. If truncation retry can still
  double the budget, that double is applied on the same re-ask (one step, both effects, still
  capped at 16384 and at most two doubles). After the nudge is spent, further truncated rounds
  follow truncation retry alone — budget doubles, no second nudge — and then the turn fails
  with the same `response incomplete (hit max_output_tokens) with no tool call` error. The
  failure log adds `required_retries=`. An `auto` round is unchanged. With the flag off, a
  truncated required round still fails on the first attempt.
- Engines before this release refuse the key (`deny_unknown_fields`): set
  `[agent] required_tool_retry = true` only together with an image built from this change.
- These crate versions are **not tagged or published** by this PR.

`lavoisier` 0.18.18 → 0.18.19. `lvz-agent` 0.1.17 → 0.1.18. Not tagged or published in this change.

## [0.18.18] — 2026-11-28

### R1: HTTP tool permissions

- `POST /v1/turns` and every text frame on `GET /v1/ws` accept two new fields: `sender`
  (the principal the caller attributes the turn to) and `allowed_tools` (a caller-side
  list that can only narrow the server policy). Unknown keys are still accepted.
- The HTTP and WebSocket gateways never run a turn with the full tool set. Every turn is
  submitted with `allowed_tools: Some(...)`. A request without `sender` — absent, null,
  empty, whitespace-only, or longer than 255 bytes — gets no tools. A room and member the
  configured maps do not constrain also gets no tools.
- The grant is the intersection of `[gateway.matrix_room_tools]` and
  `[gateway.matrix_user_tools]` (the same maps the Matrix gateway uses, read for `--serve`
  even when Matrix is off), then intersected again with `allowed_tools` when the caller
  sends that list. The caller cannot widen the server policy. `[]` means no tools.
- Provider-hosted server tools (`web_search`, `web_fetch`, `code_execution`, `x_search`,
  `collections_search`, `url_context`) are now subject to `allowed_tools`. `Some([])`
  removes them from the provider request. `None` (other gateways, and the agent when no
  allowlist is set) keeps today's behaviour.
- A client that sends no `sender` (for example an older endpoint) will therefore get no
  tools. Matrix behaviour is unchanged: `tools_for` still returns `None` when neither map
  applies, which means the full catalogue on that path only.
- These crate versions are **not tagged or published** by this PR.

`lavoisier` 0.18.17 → 0.18.18. `lvz-protocol` 0.1.10 → 0.1.11. `lvz-gw-http` 0.1.2 → 0.1.3.
`lvz-gw-matrix` 0.7.6 → 0.7.7. `lvz-agent` 0.1.16 → 0.1.17. Not tagged or published in this change.

## [0.18.17] — 2026-11-28

### Truncated rounds with no tool call (HOLD APPLY)

- The error for a round that ends `incomplete` or at `max_tokens` with no tool call now names
  the stop, the output budget sent, and the output tokens the provider reported. The old prefix
  `response incomplete (hit max_output_tokens) with no tool call` is kept, so existing matchers
  still match. With no usage reported it adds `the stream may have ended early`. On
  `xai-responses` / grok-4.3, `max_output_tokens` caps visible output only (reasoning and
  function-call tokens do not count), and `Usage.output_tokens` is the provider total including
  reasoning, so tokens used can exceed the budget without the cap being spent.
  `response.incomplete` can also come from `max_time_limit` or `max_prompt_tokens`.
- New, off by default: `--truncation-retry` / `[agent] truncation_retry = true`. Such a round is
  asked again with its output budget doubled, at most twice per turn and never above 16384. The
  truncated prose is dropped. A re-asked round still counts as the first live-ops round, so it
  keeps `tool_choice = required`. Engines before this release refuse the key
  (`deny_unknown_fields`): set it only with an image built from this change.
- No change when the flag is off apart from the error text. CLI default `max_tokens` stays 2048.
- GitHub release retries when a hosted macOS arm64 runner is not acquired (see
  `.github/workflows/release-retry.yml`).

`lavoisier` 0.18.16 → 0.18.17. `lvz-agent` 0.1.15 → 0.1.16. Not tagged in this change.

## [0.18.16] — 2026-11-25

### Background jobs on the chat path

- A long tool returns a [`JobId`] immediately. The chat loop posts one placeholder
  `tool_result` (`accepted, id=…`) and keeps the turn open. The terminal payload is a
  later user message, in finish order, not a second result for the same id. `EndTurn`
  with a job still open waits until that job finishes, times out, or the turn is
  cancelled. Dropping the event stream, including ACP `session/cancel`, cancels the job.
- At most 4 running jobs per session. The next accept is `ToolError::Execution` and the
  placeholder is `is_error`. A chat timeout does not call the tool again. The schedule
  path and `POST /v1/jobs/{id}` still poll inline, and a schedule timeout still retries.
- A legacy `ToolOutput::pending` on the chat path is polled by the host. The model is
  not required to call `poll_build`, `server_poll_wake`, or `server_poll_shutdown`.
- Running rows are stored beside the file session transcript as `{hex}.jobs.json`
  (`id`, `tool`, `session`, `started`). After a restart, power and OBS jobs fail with
  `process restarted` and are not sent again. `run_build` reattaches when
  `$BUILD_ID.code` is already in the artifact directory.
- The table is one `Mutex`. It is not held across `.await`. The cap check and the insert
  share that critical section. A row is removed once its terminal value has been copied
  into the user message, so a finished id does not stay in the map.

### Crate version bumps for crates.io

- `lvz-tools` 0.1.2 → 0.1.3 picks up the `ToolOutput.accepted` field added in `lvz-protocol` 0.1.10, so a publish no longer verifies against the old 0.1.2 sources.
- `lvz-memory` 0.3.2 → 0.3.3 picks up the switch to `Agent::run_in_session`.

`lvz-tools` 0.1.2 → 0.1.3. `lvz-memory` 0.3.2 → 0.3.3.

`lavoisier` 0.18.15 → 0.18.16. `lvz-protocol` 0.1.9 → 0.1.10. `lvz-agent` 0.1.14 → 0.1.15.
Not tagged in this change. HOLD APPLY.

## [0.18.15] — 2026-11-25

### Live-ops summary after the round cap

- After `MAX_LIVE_OPS_ROUNDS` (3) tool-capable provider calls, a live OBS/PiKVM/schedule ask makes one more call. That call sends `tool_choice=none`, an empty tool list, and no server tools, and asks the model to summarise. The prose is the answer.
- A tool call on that summary round is not run and is not forwarded. The turn ends. A fifth provider call does not happen.
- An incomplete or max-token summary is still an error. A prose answer before the cap is unchanged: it is accepted, and the summary round is not added.

`lavoisier` 0.18.14 → 0.18.15. `lvz-agent` 0.1.13 → 0.1.14. Not tagged in this change.

## [0.18.14] — 2026-11-24

### Live-ops tool choice

- A live OBS/PiKVM/schedule ask sends `tool_choice=required` on the first provider round only. Later rounds with tools send `tool_choice=auto`. An empty tool list still omits the field.
- A prose answer on that first round is accepted. The turn does not re-call the primary with `required`, and it does not start the fallback model for that miss.
- The live-ops loop stops after `MAX_LIVE_OPS_ROUNDS` (3) provider calls. An incomplete or max-token message with no tool call is still an error.
- Expected, from the loop counts rather than a live clock: a miss that used to be two primary calls plus two fallback calls is now one primary call and zero fallback calls. A tool loop that ran about four rounds plus a fallback (~13 s on grok-4.3) stops at three provider calls. Connect and pre-token stream fallback is unchanged.

`lavoisier` 0.18.13 → 0.18.14. `lvz-agent` 0.1.12 → 0.1.13.

## [0.18.13] — 2026-11-12

### Jobs route for an external clock

- `lav --serve --serve-jobs --schedule-file …` (env `LVZ_SERVE_JOBS`, `[gateway] serve_jobs`)
  serves `POST /v1/jobs/{id}` behind the same API-key guard: one attempt of a schedule job
  per call, for a caller that owns the clock, the lease and the retry chain (lvz-matrix-infra
  phase5-endpoint, S1). Body `{"scheduled_minute","idempotency_key","attempt"}`; SSE answer
  with at most one `waiting` event and one terminal `report` (or `error`). Refusals: 404
  `unknown_job`, 409 `in_progress`, 422 `bad_body`/`bad_key`/`not_a_slot`/`stale`/`bad_attempt`.
- The attempt is the Matrix scheduler's fire: direct tool call or prompt turn, pending work
  polled inline, `summarize`, the same `report_body` and retry decision (`retry_in_s`,
  `gave_up`). Hard cap `--jobs-timeout` (default 1800 s). Finished keys replay for 24 h
  (in memory). No timer runs and `schedule_run` is not registered in this mode;
  `--serve-jobs` is refused with `--serve-matrix`, and needs `--serve` and `--schedule-file`.
- New API: `lvz_gw_http::jobs::{JobRunner, JobRequest, JobReport, JobRejection}`,
  `GatewayConfig::with_jobs`, `ScheduleRegistry::run_attempt`, `CronSchedule::matches_at`.

`lavoisier` 0.18.12 → 0.18.13. `lvz-gw-http` 0.1.1 → 0.1.2. `lvz-schedule` 0.4.2 → 0.4.3.

## [0.18.12] — 2026-11-10

### Matrix crypto store

- `lvz-gw-matrix` can keep the bot's Olm/Megolm state in Postgres (`CryptoStore` on
  `matrix-sdk-crypto` 0.18) when `MATRIX_CRYPTO_STORE_SECRET` is set. SQLite remains
  the store when that variable is unset. Pickle bytes are AES-256-GCM. The key is
  HKDF-SHA256 from `MATRIX_CRYPTO_STORE_KEY`, info `lavoisier-crypto-store-v1`.
  Lookup columns (user, device, room, session, Curve25519 sender key) stay plaintext.
- Every mutating transaction updates `crypto.crypto_fence` in the same transaction
  and increases `commit_seq` by one. A predicate miss rolls back as a stale fence.
  A lost commit reply is reconciled from `(epoch, commit_seq, last_op_id)` and is
  not applied again on the machine that already advanced.
- `Crypto::receive_sync` brackets `receive_sync_changes` so the session write and
  the account write share one Postgres transaction. `since` advances only when that
  pair is known committed. An aborted pair may be re-fed once after reload. A
  committed pair is not re-fed.
- The CLI acquires the fence once before Slack, the schedule, or the memory store.
  `Crypto` uses that lease and does not run the incrementing acquire again. A null
  `migration_marker` copies `<MATRIX_STATE_DIR>/crypto` through the 0.18 read API
  from a `/tmp` copy, inside the marker transaction. `SqliteCryptoStore::open` is
  not pointed at the EFS path. If the marker does not commit, startup does not call
  `OlmMachine::with_store`.
- A Slack `Ok` after a requested handoff does not end the process before the release
  `UPDATE`. Any other Slack completion does. A parked holder does not re-acquire.
  A refreshed waiter claim, and the first lapsed foreign lease inside the load
  grace, keep `/tmp/e2ee-ready`.

### Lattice Phase 4 Port

- The Matrix gateway can dial the in-cluster wasmCloud homeserver
  `http://matrix-cs.wasmcloud.svc.cluster.local:80` with HTTP `Host`
  `matrix-cs.wasmcloud.svc` and server name `davidlee18.dev`. See
  [`docs/PHASE4-PORT.md`](docs/PHASE4-PORT.md).
- Gate G4 is `lav --matrix-probe` (send, then `/sync` read-back). Lattice
  `MATRIX_REGISTER` requires `MATRIX_REGISTRATION_TOKEN`
  (`m.login.registration_token`) and is refused without it.
- `lav --matrix-probe` creates a room when `MATRIX_PROBE_ROOM` is unset or the send
  is refused with `M_FORBIDDEN` / `not in room`, then reads that event back from
  `/sync`. A room that accepts the send is not recreated (`createRoom` is not
  idempotent). The image digest the lattice job runs is rolled separately.
- The ECS spider42 path is unchanged when the lattice variables are unset.

`lavoisier` 0.18.11 → 0.18.12. `lvz-gw-matrix` 0.7.5 → 0.7.6.

## [0.18.11] — 2026-10-22

### Security

- Matrix `MatrixGateway::tools_for` fails closed when `[gateway.matrix_user_tools]` is non-empty
  and the sender is not listed. The turn allowlist is `Some([])`, so no tools are advertised or
  callable — including in a room with no `[gateway.matrix_room_tools]` entry. An unlisted sender
  previously received that room's tool set, or an unconstrained set when the room had no entry.
- An empty or absent member map is unchanged: the room set applies, and a room with no entry stays
  unconstrained. A listed member is still the intersection of the room and member sets when both
  apply, and that member's own set when the room has no entry.
- Scheduled jobs still bypass the member map. A tool job dispatches through the shared registry,
  and a prompt job is submitted with no sender.

`lavoisier` 0.18.10 → 0.18.11. `lvz-gw-matrix` 0.7.4 → 0.7.5. No tag.
