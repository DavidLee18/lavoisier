# Differences from the Rust CLI (L1)

The Rust workspace is unchanged. These are the intentional or forced
differences in the Haskell L1 port.

## Stage boundary

After flags and config parse successfully, the Haskell binary prints

```text
lavoisier: error: Haskell L1 stops after protocol, config, and CLI parse; provider clients land in L2
```

and exits 1. The Rust binary continues into provider construction. A
one-shot ask without `XAI_API_KEY` therefore fails with a different
message until L2.

## Help text

`--help` and `--version` match the Rust binary when `LANG=en_US.UTF-8`
and the `LVZ_*` variables that clap prints are unset. The help text is
the recorded clap output, printed one line at a time. A single 24 KiB
help string overflows the brooks interpreter stack.

## Parse errors

Unknown flags, missing values, and invalid `--provider`,
`--thinking-budget`, and `--server-tools` values match the recorded
clap stderr and exit code 2.

A bad `--legion-debater` / `--fallback` spec is reported as
`error: bad spec ...` with exit 2. clap reports the same `bad spec`
text through its value parser; the surrounding clap framing was not
separately golden-checked.

## Config errors

Exit codes match: a missing `--config` file and a rejected config both
exit 1, and stderr starts with `lavoisier: error:`.

The diagnostic text differs:

- A missing file matches the Rust text. brooks reports
  `openFile: errno 2`; the loader rewrites errno 2 to
  `No such file or directory (os error 2)`.
- TOML syntax errors and unknown-field errors use the brooks TOML
  parser and this port's field checker, not the `toml` crate's
  caret display. Unknown fields are still rejected, and the message
  names the field.

## Language and runtime

- brooks has no `async`, no tokio task-locals, and no trait objects.
  Protocol contracts (`Provider`, `Tool`, `Gateway`, `Tuner`,
  `Deliberator`, `ToolGate`) are represented as data and pure
  functions in L1. Later stages will use `IO` records.
- `TurnContext`, confirmed-call, and work-scope storage are not
  task-local. L1 ports the pure `resolveOrigin` decision only.
- Token counts and similar integers are `Integer`.
- JSON object key order follows brooks `Data.Map` (sorted), not
  serde's struct field order. Round-trip tests compare decoded
  values.
- `Directory` is the brooks module name. There is no
  `System.Directory` file in the pinned tree.
- Record update of the 79-field `Cli` value is rejected by this
  brooks pin (`cliAgent` is reported as not a record field) when
  `defaultCli` is in the same module. Setters rebuild the value
  with a case match instead. This is listed as brooks work.
- A positional 79-argument `defaultCli` also breaks those updates.
  `defaultCli` is written with record construction.

## Out of scope for L1

Postgres `pg_crypto`, the TUI, tree-sitter, and standalone
`--serve-matrix` are deferred, as in the approved stage plan.
`--help` still documents those flags so the L1 help text matches
the current Rust binary.

## brooks gaps found while porting L1

1. Record update of a large CLI record is rejected in the
   circumstances above. Case reconstruction is the workaround.
2. Forcing one help string of about 24 KiB overflows the
   interpreter stack. Line-by-line printing is the workaround.
3. `System.Directory` is not loadable; the module is `Directory`.
4. Config and JSON error text does not match the Rust crates.
5. Unauthenticated `git clone` of `origin.cursor.com/davidlee18/brooks`
   fails. GitHub Actions fetches the pin over SSH with the repository
   secret `BROOKS_ORIGIN_SSH_KEY`.
