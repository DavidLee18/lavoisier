#!/usr/bin/env bash
# Replay Rust-recorded CLI fixtures against the Haskell L1 binary.
# Help, version, and clap-shaped parse errors must match exactly.
# Config-load errors must match the exit code. Message text differs where
# brooks TOML diagnostics differ from the toml crate; those cases are listed
# in hs/DIFFERENCES.md and checked for the stable prefix and exit code.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BROOKS_ROOT="${BROOKS_ROOT:-$ROOT/../brooks}"
BRK="$ROOT/hs/dist/lav.brk"
RT="${BROOKS_RT:-}"
if [[ -z "$RT" ]]; then
  if [[ -x "$BROOKS_ROOT/target/release/brooks-rt" ]]; then
    RT="$BROOKS_ROOT/target/release/brooks-rt"
  else
    RT="$BROOKS_ROOT/target/debug/brooks-rt"
  fi
fi

run_hs() {
  local out="$1" err="$2"
  shift 2
  set +e
  "$RT" --max-steps 0 --heap-bytes 134217728 "$BRK" "$@" >"$out" 2>"$err"
  local ec=$?
  set -e
  echo "$ec"
}

fail=0
exact() {
  local name="$1"
  shift
  local ec
  ec="$(run_hs /tmp/hs-gold.out /tmp/hs-gold.err "$@")"
  if [[ "$ec" != "$(cat "$ROOT/hs/golden/$name.exit")" ]]; then
    echo "FAIL $name exit $ec != $(cat "$ROOT/hs/golden/$name.exit")" >&2
    fail=1
  fi
  if ! cmp -s "$ROOT/hs/golden/$name.stdout" /tmp/hs-gold.out; then
    echo "FAIL $name stdout" >&2
    diff -u "$ROOT/hs/golden/$name.stdout" /tmp/hs-gold.out | head -20 >&2 || true
    fail=1
  fi
  if ! cmp -s "$ROOT/hs/golden/$name.stderr" /tmp/hs-gold.err; then
    echo "FAIL $name stderr" >&2
    diff -u "$ROOT/hs/golden/$name.stderr" /tmp/hs-gold.err | head -20 >&2 || true
    fail=1
  fi
  if [[ "$fail" -eq 0 ]]; then
    echo "ok $name"
  fi
}

# LANG is part of the recorded --help text.
export LANG=en_US.UTF-8
unset LVZ_PROVIDER LVZ_MODEL LVZ_LOG_LEVEL LVZ_SERVE_ADDR || true

exact help --help
exact version --version
exact unknown --not-a-flag
exact missing_value --model
exact bad_provider --provider bogus
exact bad_thinking --thinking-budget nope
exact bad_server_tool --server-tools web_serach

# Config errors: exit code must match. Stderr must start with the Rust prefix.
config_case() {
  local name="$1"
  shift
  local ec
  ec="$(run_hs /tmp/hs-gold.out /tmp/hs-gold.err "$@")"
  local want
  want="$(cat "$ROOT/hs/golden/$name.exit")"
  if [[ "$ec" != "$want" ]]; then
    echo "FAIL $name exit $ec != $want" >&2
    fail=1
    return
  fi
  if ! grep -q '^lavoisier: error:' /tmp/hs-gold.err; then
    echo "FAIL $name stderr missing lavoisier: error prefix" >&2
    cat /tmp/hs-gold.err >&2
    fail=1
    return
  fi
  echo "ok $name (exit $ec; config diagnostic text may differ, see DIFFERENCES.md)"
}

exact missing_config --config /tmp/does-not-exist-lavoisier.toml

work="$(mktemp -d)"
printf '[agent]\nnonsense = 1\n' > "$work/bad.toml"
config_case unknown_key --config "$work/bad.toml"
printf '[provider]\nprovider = "antropic"\n' > "$work/badprov.toml"
config_case bad_cfg_provider --config "$work/badprov.toml"
printf '[provider]\nfallback = ["anthropc:claude"]\n' > "$work/badfb.toml"
config_case bad_fallback --config "$work/badfb.toml"
printf '[[provider.server_tools]]\nkind = "code_execution"\nallowed_domains = ["x"]\n' > "$work/badst.toml"
config_case bad_server_filter --config "$work/badst.toml"
rm -rf "$work"

if [[ "$fail" -ne 0 ]]; then
  exit 1
fi
echo "golden fixtures: all checked cases passed"
