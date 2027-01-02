#!/usr/bin/env bash
# Run the Haskell L1 unit tests and the golden CLI fixtures.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BROOKS_ROOT="${BROOKS_ROOT:-$ROOT/../brooks}"
"$ROOT/hs/scripts/build.sh"

RT="${BROOKS_RT:-}"
if [[ -z "$RT" ]]; then
  if [[ -x "$BROOKS_ROOT/target/release/brooks-rt" ]]; then
    RT="$BROOKS_ROOT/target/release/brooks-rt"
  else
    RT="$BROOKS_ROOT/target/debug/brooks-rt"
  fi
fi

"$RT" --max-steps 0 --heap-bytes 268435456 "$ROOT/hs/dist/lav-test.brk"
"$ROOT/hs/scripts/replay-golden.sh"
