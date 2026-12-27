# Publishing to crates.io + cargo-binstall

`lavoisier` is a Cargo workspace, so the binary crate (`lavoisier`) and its 15 library crates
(`lvz-*`) are published to crates.io **in dependency order**. End users then install a prebuilt
binary with `cargo binstall lavoisier` (no Rust toolchain needed) or build from source with
`cargo install lavoisier` (no `protoc` needed — `lvz-xai`'s gRPC bindings are committed; see below).

## Prerequisites (one-time)

- A crates.io account + token: `cargo login`.
- **Confirm the crate names are available** on crates.io: `lavoisier` and every `lvz-*` below. If one
  is taken, rename it (in its `Cargo.toml` and in `[workspace.dependencies]` in the root `Cargo.toml`).
- `protoc` is **not** required to publish — `lvz-xai`'s generated bindings are committed
  (`crates/lvz-xai/src/generated/xai_api.rs`), so `cargo publish`'s verify build (and docs.rs, and
  `cargo install`) compiles them without invoking `protoc`. You only need `protoc` to *regenerate*
  those bindings after bumping the vendored proto (`LVZ_XAI_REGEN=1 cargo build -p lvz-xai`).
- A clean, committed tree on `main`; everything green (`cargo test`, `clippy`, `fmt`).

## 1. Publish the crates (in this order)

Each crate must already be on crates.io before the crates that depend on it. Dry-run first:

```sh
for c in lvz-protocol lvz-xai lvz-anthropic lvz-claude-cli lvz-google lvz-gw-a2a \
         lvz-gw-acp lvz-gw-http lvz-gw-slack lvz-gw-tui lvz-legion lvz-mcp lvz-context \
         lvz-tools lvz-agent lvz-memory lvz-schedule lvz-gw-cron lvz-gw-matrix lvz-tune lavoisier; do
  cargo publish -p "$c" --dry-run || break
done
```

Then publish for real, **in this order**. Two limits to know:
- `cargo publish` already waits for each version to index before returning, so deps resolve.
- crates.io rate-limits **brand-new crate names** to ~1 per 10 minutes (after a small burst). On a
  fresh workspace the first ~5 publish immediately, then you'll get `429 Too Many Requests` with a
  "try again after" time. The loop below **waits out the 429 and retries**, so the whole set
  (~14 new crates) completes hands-off in roughly 1.5 hours:

```sh
for c in lvz-protocol lvz-xai lvz-anthropic lvz-claude-cli lvz-google lvz-gw-a2a \
         lvz-gw-acp lvz-gw-http lvz-gw-slack lvz-gw-tui lvz-legion lvz-mcp lvz-context \
         lvz-tools lvz-agent lvz-memory lvz-schedule lvz-gw-cron lvz-gw-matrix lvz-tune lavoisier; do
  until out=$(cargo publish -p "$c" 2>&1); do
    echo "$out" | grep -qiE '429|Too Many Requests' || { echo "$out" | tail; echo "HARD FAIL: $c"; exit 1; }
    echo "rate-limited on $c — sleeping 11m…"; sleep 660
  done
done
```

(Once published, *version bumps* are not new-crate publishes, so they are not subject to this
limit — only the initial publish of each new name is. A higher limit can be requested from
help@crates.io.)

Note: publishing is **public and effectively permanent** (a version can be yanked but not deleted).
Bump only the crates whose source actually changed (and any crate that depends on a bumped crate, so its
version requirement still resolves); leave the rest at their published version. Latest changed set
(`v0.19.6`): **silent scheduled tool jobs** (#86). A tool job may set `"silent": true`; the tool
still runs and is logged, and Matrix is not posted. `lvz-schedule` (0.5.1→**0.6.0** — public
`ScheduleJob`, `FireReport`, and `AttemptReport` gain `silent`; `ScheduleConfigError` gains
`SilentPrompt` and `SilentSummarize`), `lvz-gw-http` (0.3.0→**0.4.0** — public `JobReport` gains
`silent`), `lvz-gw-cron` (0.5.1→**0.6.0** — re-exports `CronSchedule`, and `^0.5.1` does not
resolve 0.6.0), `lvz-gw-matrix` (0.8.1→**0.9.0** — `with_schedule` takes `ScheduleRegistry`,
and `^0.5.1` does not resolve 0.6.0) and `lavoisier` (0.19.5→**0.19.6**). Publish order:
`lvz-gw-http` → `lvz-schedule` → `lvz-gw-cron` → `lvz-gw-matrix` → `lavoisier`. Other crates
stay put. Do not tag or publish from the draft that introduces this note.
Earlier changed set
(`v0.19.5`): **request confirmation loop** (#82). `request_confirmation` records the named tool;
one later affirmative runs those arguments, and a decline clears the pending row. `lvz-agent`
(0.2.1→**0.3.0** — public `hold_or_record` returns `Option<Hold>`),
`lvz-memory` (0.4.0→**0.5.0** — `SessionAgent::new` takes `Agent`, and `^0.2.1` does not resolve
0.3.0) and `lavoisier` (0.19.4→**0.19.5** — same `lvz-agent` requirement, and `^0.4.0` does not
resolve `lvz-memory` 0.5.0). `lvz-protocol` stays **0.2.1** (comment only in `tool.rs`). Publish
order: `lvz-agent` → `lvz-memory` → `lavoisier`. Other crates stay put. Do not tag or publish
from the draft that introduces this note.
Earlier changed set
(`v0.19.3`): **job report JPEG**. `POST /v1/jobs/{id}` may include `image` (the first JPEG).
`lvz-gw-http` (0.2.1→**0.3.0** — public `JobReport.image`; `ReportImageError::TooLarge` over
`MAX_TOOL_IMAGE_BASE64`) and `lavoisier` (0.19.1→**0.19.3** — fills that field; `0.19.2` was never
published). Publish order: `lvz-gw-http` → `lavoisier`. Other crates stay put. Do not tag or
publish from the draft that introduces this note.
Earlier changed set
(`v0.19.1`): **jobs SSE hang**. `POST /v1/jobs/{id}` ends at `--jobs-timeout` and does not start a
summary turn after the cap. `lvz-gw-http` (0.2.0→**0.2.1** — additive `GatewayConfig::with_jobs_timeout`),
`lvz-schedule` (0.5.0→**0.5.1**), `lvz-gw-cron` (0.5.0→**0.5.1** — depends on `lvz-schedule`),
`lvz-gw-matrix` (0.8.0→**0.8.1** — depends on `lvz-schedule`) and `lavoisier` (0.19.0→**0.19.1**).
All patches. Publish order (dependencies first, `lavoisier` last): `lvz-gw-http` → `lvz-schedule` →
`lvz-gw-cron` → `lvz-gw-matrix` → `lavoisier`. The §1 loops already include every bumped crate, in
that relative order, plus `lvz-xai`, `lvz-gw-a2a`, `lvz-gw-acp`, `lvz-gw-tui`, and `lvz-mcp`. The
other crates stay put. Do not tag or publish from the draft that introduces this note.
Earlier changed set
(`v0.19.0`): **confirm gate, trace, detached jobs, cancel, async attempts**, plus a minor bump of every
already-published crate whose public API exposes a type from a crate bumped here. In publish order:
`lvz-protocol` 0.1.12→**0.2.0**, `lvz-xai` 0.1.4→**0.1.5** (never published), `lvz-anthropic`
0.1.3→**0.2.0**, `lvz-claude-cli` 0.2.0→**0.3.0**, `lvz-google` 0.2.1→**0.3.0**, `lvz-gw-a2a`
0.1.1→**0.2.0**, `lvz-gw-acp` 0.2.2→**0.3.0**, `lvz-gw-http` 0.1.3→**0.2.0**, `lvz-gw-slack`
0.2.2→**0.3.0**, `lvz-gw-tui` 0.1.2→**0.2.0**, `lvz-legion` 0.1.5→**0.2.0**, `lvz-mcp` 0.1.1→**0.2.0**,
`lvz-tools` 0.1.3→**0.2.0**, `lvz-agent` 0.1.19→**0.2.0**, `lvz-memory` 0.3.3→**0.4.0**, `lvz-schedule`
0.4.3→**0.5.0**, `lvz-gw-cron` 0.4.3→**0.5.0**, `lvz-gw-matrix` 0.7.7→**0.8.0**, `lvz-tune`
0.2.0→**0.3.0**, `lavoisier` 0.18.20→**0.19.0**. `lvz-context` stays **0.2.0** and `lvz-buildlog` stays
**0.1.0** (neither depends on a bumped crate). Publish order (dependencies first, `lvz-xai` immediately
after `lvz-protocol`, `lavoisier` last): `lvz-protocol` → `lvz-xai` → `lvz-anthropic` → `lvz-claude-cli`
→ `lvz-google` → `lvz-gw-a2a` → `lvz-gw-acp` → `lvz-gw-http` → `lvz-gw-slack` → `lvz-gw-tui` →
`lvz-legion` → `lvz-mcp` → `lvz-tools` → `lvz-agent` → `lvz-memory` → `lvz-schedule` → `lvz-gw-cron` →
`lvz-gw-matrix` → `lvz-tune` → `lavoisier`.
Do not publish from the draft that introduces this note.
Earlier changed set
(`v0.18.20`): **abort a required Responses round on the first message item**. `lvz-protocol`
(0.1.11→**0.1.12** — `ChatRequest::abort_message_before_tool`, not sent on the provider wire,
and `StopReason::MESSAGE_BEFORE_TOOL`), `lvz-xai` (0.1.4→**0.1.5** — drops the SSE body at the
first `message` item before any `function_call` when that bit is set and `tool_choice` is
`required`), `lvz-agent` (0.1.18→**0.1.19** — arms that bit only while
`--required-tool-retry` still has its one retry, then re-asks on the existing nudge path) and
`lavoisier` (0.18.19→**0.18.20**). Publish order `lvz-protocol` → `lvz-xai` and `lvz-agent` →
`lavoisier`. The other crates stay put (`lvz-memory`'s caret on `lvz-agent` still accepts
0.1.19, and dependents of `lvz-protocol` 0.1.11 still accept 0.1.12). Do not tag from this
note until the draft is merged.
Earlier changed set
(`v0.18.19`): **required tool choice on the first round, and one nudge retry**. `lvz-agent`
(0.1.17→**0.1.18** — first model round that offers tools sends `tool_choice=required`; later
rounds stay `auto`; `--required-tool-retry` / `[agent] required_tool_retry` re-asks one truncated
required round with a user nudge and the same budget, doubling that budget on the same re-ask
when truncation retry is also on) and `lavoisier` (0.18.18→**0.18.19**). Publish order
`lvz-agent` → `lavoisier`. The other crates stay put (`lvz-memory` depends on `lvz-agent` with a
caret range that still accepts 0.1.18, so it needs no republish). Do not tag from this note
until the draft is merged.
Earlier changed set
(`v0.18.17`): **truncated rounds with no tool call**. `lvz-agent` (0.1.15→**0.1.16**) and
`lavoisier` (0.18.16→**0.18.17**). Publish order `lvz-agent` → `lavoisier`. The other crates stay
put (`lvz-memory`'s `^0.1.15` still accepts 0.1.16, so it needs no republish). The GitHub release
is triggered only by `git push origin v0.18.17`, after the crates publish. A macOS arm64 "not
acquired" cancel is retried by `.github/workflows/release-retry.yml` (or can be re-run by hand).
Raising `timeout-minutes` does not help. Do not tag from this note until the draft is merged.
Earlier changed set
(`v0.18.15`): **live-ops summary after the cap**. `lvz-agent` (0.1.13→**0.1.14** — after
`MAX_LIVE_OPS_ROUNDS` the loop makes one `tool_choice=none` call with no tools and accepts
that prose; patch, so `lvz-memory`'s `^0.1.12` still resolves and it needs **no** republish)
and `lavoisier` (0.18.14→**0.18.15**). Publish order `lvz-agent` → `lavoisier`. The other
crates stay put. Do not tag from this note until the draft is merged.
Earlier changed set
(`v0.18.14`): **live-ops tool choice**. `lvz-agent` (0.1.12→**0.1.13** — live-ops sends
`tool_choice=required` on the first provider round only, accepts a prose first answer without a
fallback, and caps the loop at `MAX_LIVE_OPS_ROUNDS` (3); patch, so `lvz-memory`'s `^0.1.12` still
resolves and it needs **no** republish) and `lavoisier` (0.18.13→**0.18.14**). Publish order
`lvz-agent` → `lavoisier`. The other crates stay put.
Earlier changed set
(`v0.18.13`): **jobs route for an external clock**. `lvz-schedule` (0.4.2→**0.4.3** —
`ScheduleRegistry::run_attempt` and `CronSchedule::matches_at`), `lvz-gw-http` (0.1.1→**0.1.2** —
`POST /v1/jobs/{id}` behind the API-key guard) and `lavoisier` (0.18.12→**0.18.13** — `lav --serve
--serve-jobs --schedule-file`). Publish order `lvz-schedule` → `lvz-gw-http` → `lavoisier`. The
other crates stay put.
Earlier changed set
(`v0.18.12`): **fenced Postgres CryptoStore**. `lvz-gw-matrix` (0.7.5→**0.7.6** — Postgres
`CryptoStore` behind `MATRIX_CRYPTO_STORE_SECRET`, pair-bracketed `receive_sync`, poison on a
stale fence or unknown commit, one-shot SQLite copy under the fence) and `lavoisier`
(0.18.11→**0.18.12** — one incrementing acquire before the gateways, Slack handoff supervisor).
Publish order `lvz-gw-matrix` → `lavoisier`. The other crates stay put.
Earlier changed set
(`v0.18.11`): **Matrix member-tool fail-closed**. `lvz-gw-matrix` (0.7.4→**0.7.5** — when
`matrix_user_tools` is non-empty, `tools_for` returns `Some([])` for a sender absent from the map,
so no tools are advertised or callable; an empty or absent map is unchanged, listed members still
intersect with the room policy, and scheduled jobs still bypass the member map) and `lavoisier`
(0.18.10→**0.18.11** — republish so the binary picks up the fix). Both semver-compatible patches;
publish order `lvz-gw-matrix` → `lavoisier`. The other crates stay put. Do not tag from this note.
Earlier changed set
(`v0.9.1`): **legion grounding fix** — the council was arguing in a vacuum (no persona, no tools), so a
gateway bot with a `PERSONA.md` and real tools would deliberate, synthesise a *refusal* ("I'm not that
bot / I can't do that"), and seed that into the executor — which then obeyed it instead of calling the
tools. Fix: the agent now hands the council a `DeliberationContext` (the executor's system prompt + this
turn's advertised tools) via a new **additive, backward-compatible** trait method
`Deliberator::deliberate_with_context` (defaults to delegating to the bare `deliberate`, so pre-existing
impls are untouched). `lvz-protocol` (0.1.2→**0.1.3** — new `DeliberationContext` + provided method;
additive ⇒ patch, dependents' `^0.1` still resolve, so the unchanged crates need **no** republish);
`lvz-legion` (0.1.0→**0.1.2** — `Panel` overrides `deliberate_with_context`, appending persona + tool
catalogue to every phase's system prompt, and fires `ctx.progress` per phase); `lvz-agent`
(0.1.2→**0.1.4** — calls `deliberate_with_context` with `config.system` + `tool_defs`, and streams the
council's phase notices as `Event::Notice`); and `lavoisier` (0.9.0→**0.9.1** — picks up the fix; the CLI
prints `Event::Notice` as `[notice] …`).
This release also bundles a **Matrix "thinking" fix**: the typing indicator lapsed after the server's
30 s timeout during the ~60 s+ silent deliberation, so the gateway now keeps it alive on a 20 s timer and
renders `Event::Notice` progress lines as short messages. That adds a new **additive** `Event::Notice(String)`
variant — additive under 0.x (every in-workspace `Event` consumer already has a wildcard arm, and staying
in `0.1.x` means all crates resolve to the single `lvz-protocol 0.1.4`, so the unchanged crates need **no**
republish — same reasoning as v0.6.0's `TurnRequest.allowed_tools`). So `lvz-protocol` is **0.1.2→0.1.4**
(grounding context **and** `Event::Notice`) and `lvz-gw-matrix` is **0.5.0→0.5.1** (keep-alive + notice
rendering). Publish order `lvz-protocol` → `lvz-legion` → `lvz-agent` → `lvz-gw-matrix` → `lavoisier`
(`lvz-legion`/`lvz-agent`/`lvz-gw-matrix` all only need the new `lvz-protocol`, so their relative order is
free). The other eleven crates stay put.
Earlier changed set
(`v0.9.0`): the **legion council** — a panel of provider+model debaters that draft, critique each other,
and have a judge synthesise one agreed plan that seeds the executor before the loop (deliberate-then-act;
supersedes the single advisor). New crate `lvz-legion` (**0.1.0** — the `Panel`/`Debater` council + the
draft→critique→judge engine; claim the name); `lvz-protocol` (0.1.1→**0.1.2** — additive `Deliberator`
contract + `Deliberation`/`DeliberateError`; additive ⇒ patch, dependents' `^0.1` still resolve, so the
unchanged crates need **no** republish); `lvz-agent` (0.1.1→**0.1.2** — additive `Agent::with_legion` + the
pre-pass branch in `run_loop` + a new `tracing` dep; additive ⇒ patch); and `lavoisier` (0.8.0→**0.9.0** —
`--legion-debater`/`--legion-judge`/`--legion-rounds` + the `[legion]` config section). Publish order
`lvz-protocol` → `lvz-legion` → `lvz-agent` → `lavoisier` (`lvz-legion` and `lvz-agent` both only need the
new `lvz-protocol`, so their relative order is free). The other thirteen crates stay put.
Earlier changed set
(`v0.8.0`): **structured logging**. `--log-level`/`LVZ_LOG_LEVEL`/`[log] level` installs a `tracing`
collector on stderr (RUST_LOG-style `EnvFilter` directives), and the 74 operator diagnostics moved from
`eprintln!` to `tracing`. Each library crate gained a `tracing` dependency and its stderr output now
flows through a filter, so all take a **minor** bump: `lvz-memory` (0.2.1→**0.3.0**), `lvz-schedule`
(0.1.0→**0.2.0**), `lvz-gw-slack` (0.1.0→**0.2.0**), `lvz-gw-cron` (0.3.1→**0.4.0**), `lvz-gw-matrix`
(0.4.0→**0.5.0**), and `lavoisier` (0.7.1→**0.8.0**, the new flag + `[log]` section). Under 0.x the
minor slot is the incompatible one, and these bumps mean dependents' `^0.x` requirements no longer
resolve — so the workspace pins move with them. Publish order `lvz-schedule` → `lvz-gw-matrix` →
`lvz-gw-cron` → `lvz-gw-slack` → `lvz-memory` → `lavoisier` (`lvz-schedule` must precede the two
gateways that depend on it). `lvz-tools` was untouched — its one `eprintln!` is `#[cfg(test)]`
scaffolding, not a diagnostic — so it stays at 0.1.0, as do the other nine crates.
Earlier changed set
(`v0.7.0`): the **Matrix `schedule`** feature. `lvz-schedule` (**0.1.0 — new crate**, claim the name:
the UTC cron engine moved out of `lvz-gw-cron`, plus the job/action model, the live job registry, and
the `schedule_*` tools), `lvz-gw-cron` (0.3.1 — `mod cron` moved to `lvz-schedule` and re-exported;
**public API identical**, so a patch), `lvz-gw-matrix` (**0.4.0** — new `with_schedule`/
`with_schedule_room` builders and the in-loop scheduler; additive, but a feature ⇒ minor) and
`lavoisier` (**0.7.0** — `--schedule-file`/`--schedule-room`/`--schedule-retry-*`, the `[gateway]`
keys, and the `build_tool_registry` extraction so the agent and scheduler share one registry).
Publish order `lvz-schedule` → `lvz-gw-matrix` → `lvz-gw-cron` → `lavoisier` (note `lvz-schedule`
depends on `lvz-tools`, so it must follow it in the full-workspace order above). The other eleven
crates stay put.
Earlier changed set
(`v0.6.6`): `lvz-gw-cron` (**0.3.0** — cron fires now **retry on failure** (a rejected submit or a
mid-turn stream error) up to `retry_max` times with a fixed `retry_wait`; `parse_cli`/`parse_file`
gained retry-default params, a **breaking** public-API change ⇒ a **minor** bump, not a patch) and
`lavoisier` (0.6.6 — `--cron-retry-max`/`--cron-retry-wait` + `[gateway]` keys, and republish so the
tagged binary picks up the new `lvz-gw-cron`). Publish order `lvz-gw-cron` → `lavoisier`; the workspace
pin moved to `0.3.0` so `lavoisier` resolves the new minor. The other thirteen crates stay put.
Earlier changed set
(`v0.6.5`): `lvz-gw-matrix` (0.3.6 — the unencrypted-send **transaction counter is seeded from a
per-process timestamp** (`process_seed`, nanos since epoch) instead of restarting at 0 each boot, so
txn ids never collide with a prior run's and get silently deduped by the homeserver) and `lavoisier`
(0.6.5 — republish so the tagged binary picks up the change). Both semver-compatible patches; publish
order `lvz-gw-matrix` → `lavoisier`. The other thirteen crates stay put.
Earlier changed set
(`v0.6.4`): `lvz-gw-matrix` (0.3.5 — the 👀 ack reaction is **swapped for a ✅/❌ outcome reaction** when
the turn resolves: `react` returns the reaction event id, new `redact` + `finish_reaction` retract the
ack and react success/failure) and `lavoisier` (0.6.4 — republish so the tagged binary picks up the
change). Both semver-compatible patches; publish order `lvz-gw-matrix` → `lavoisier`. The other
thirteen crates stay put.
Earlier changed set
(`v0.6.3`): `lvz-gw-matrix` (0.3.4 — **addressable engagement** (mention/reply gate, DM-exempt) plus
live **reaction / typing / per-tool-call notices**) and `lavoisier` (0.6.3 — republish so the tagged
binary picks up the change). Both semver-compatible patches; publish order `lvz-gw-matrix` →
`lavoisier`. The other thirteen crates stay put.
Earlier changed set
(`v0.6.2`): `lvz-gw-matrix` (0.3.3 — **cross-signing identity bootstrapped once on startup** under the
`e2ee` feature, gated on `cross_signing_status().is_complete()`) and `lavoisier` (0.6.2 — republish so
the tagged binary picks up the change).
Earlier changed set
(`v0.6.1`): `lvz-gw-matrix` (0.3.2 — Matrix gateway **startup retry with exponential backoff** on
transient bind failures so a homeserver restart doesn't kill a fresh task) and `lavoisier` (0.6.1 —
republish to ship the fix in the binary).
Earlier changed set
(`v0.6.0`): the Matrix room/member **tool permissions** feature. `lvz-protocol` (0.1.1 — additive
`TurnRequest.allowed_tools` field; a constructor default keeps it semver-compatible, so dependents'
`^0.1` requirements still resolve and the unchanged crates need **no** republish), `lvz-agent` (0.1.1
— `run_seeded_with_tools` + per-turn tool gating in `run_loop`), `lvz-memory` (0.2.1 — forwards
`allowed_tools`), `lvz-gw-matrix` (0.3.1 — allowed-rooms, per-room/member tool policy, home-room
shutdown notice), and `lavoisier` (0.6.0 — the new `[gateway]` Matrix knobs + `select_all` graceful
shutdown). All bumps are **semver-compatible** (patch/leaf), so only these five republish — the other
nine `lvz-*` crates stay put. Publish order: `lvz-protocol` → `lvz-agent` → `lvz-memory` →
`lvz-gw-matrix` → `lavoisier`.
Earlier (`v0.5.0`): `lvz-gw-slack` (0.1.0 — **new crate**, claim the name), `lvz-gw-matrix` (0.3.0 —
token/whoami auth + stable device id, persistent SQLite crypto store, sender allowlist), and
`lavoisier` (0.5.0 — `--serve-slack` + the new Matrix/config knobs). `lvz-tools` changed test-only
code (no functional change), so it stayed at 0.1.0.
Earlier: `v0.4.0` bumped `lavoisier` only (0.4.0 — lib+bin `main_with` custom-tool entry point);
`v0.3.1` bumped `lvz-gw-matrix` (0.2.2, auto-join) + `lavoisier`; `v0.3.0` bumped `lvz-memory`
(0.2.0) + `lavoisier`; `v0.2.1` was a `lvz-gw-matrix` E2EE fix; `v0.2.0` bumped `lvz-gw-cron` (new),
`lvz-gw-matrix`, and `lavoisier`. The remaining crates are still at `0.1.0`. (`examples/private-tools`
is `publish = false` — never published.)

## 2. Cut a release → prebuilt binaries → `cargo binstall`

`cargo binstall lavoisier` downloads a prebuilt binary from the GitHub release matching the crate
version. Tag the version to trigger `.github/workflows/release.yml`, which builds and uploads
`lavoisier-<target>.tar.gz` for macOS (arm64/Apple Silicon) and Linux (x64/arm64):

```sh
git tag v0.4.0
git push origin v0.4.0
```

Once the release assets are up, verify:

```sh
cargo binstall lavoisier      # fetches the prebuilt binary
lavoisier --help
```

## Notes

- **docs.rs**: builds fine for every crate — `lvz-xai`'s bindings are pre-generated and committed
  (`src/generated/xai_api.rs`), so no `protoc` is needed at docs-build time. `lvz-gw-matrix` sets
  `[package.metadata.docs.rs] features = ["e2ee"]` so its (default-off) crypto module documents too.
- **Version bumps**: keep all crates at the same version. Bump together, re-run §1, then a new tag for §2.
- **`e2ee` feature**: `lvz-gw-matrix` (and the `lavoisier` passthrough) gain an optional `e2ee` feature
  pulling `matrix-sdk-crypto`/`ruma`. It's **off by default**, so it doesn't affect the standard publish
  or the MSRV-1.88 default build — but a consumer enabling it needs Rust ≥ 1.93. Publishing is unaffected
  (optional deps publish fine); just don't bump the workspace MSRV on its account.
- The vendored xAI protos (Apache-2.0) ship inside `lvz-xai` (`crates/lvz-xai/proto/`, see its
  `VENDOR.md`); the rest of the workspace is MIT.
