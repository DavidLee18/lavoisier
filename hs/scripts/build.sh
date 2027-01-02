#!/usr/bin/env bash
# Build the Haskell L1 port with the pinned brooks compiler.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BROOKS_ROOT="${BROOKS_ROOT:-$ROOT/../brooks}"
PIN="$(tr -d '[:space:]' < "$ROOT/hs/BROOKS_PIN")"

if [[ ! -d "$BROOKS_ROOT/.git" ]]; then
  echo "brooks checkout missing at $BROOKS_ROOT" >&2
  exit 1
fi
got="$(git -C "$BROOKS_ROOT" rev-parse HEAD)"
if [[ "$got" != "$PIN" ]]; then
  echo "brooks HEAD is $got, expected pin $PIN" >&2
  exit 1
fi

if [[ ! -x "$BROOKS_ROOT/dist-newstyle/build/x86_64-linux/ghc-9.4.7/brooks-hs-0.1.0.0/build/brooks-bc/brooks-bc" ]]; then
  (cd "$BROOKS_ROOT" && ./scripts/build.sh)
fi

BC="${BROOKS_BC:-$BROOKS_ROOT/dist-newstyle/build/x86_64-linux/ghc-9.4.7/brooks-hs-0.1.0.0/build/brooks-bc/brooks-bc}"
if [[ ! -x "$BC" ]]; then
  # cabal list-bin after a fresh build
  # shellcheck source=/dev/null
  source "$BROOKS_ROOT/scripts/cabal-env.sh"
  BC="$(cd "$BROOKS_ROOT" && cabal list-bin exe:brooks-bc)"
fi

mkdir -p "$ROOT/hs/dist"
# brooks resolves imports from the directory of the file passed to compile,
# and lib/ from the working directory. Compile from the brooks checkout.
(
  cd "$BROOKS_ROOT"
  "$BC" compile "$ROOT/hs/src/Main.hs" -o "$ROOT/hs/dist/lav.brk"
  "$BC" compile "$ROOT/hs/src/TestMain.hs" -o "$ROOT/hs/dist/lav-test.brk"
)
echo "built $ROOT/hs/dist/lav.brk"
