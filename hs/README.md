# Lavoisier Haskell port (L1)

This directory is the start of the Haskell rewrite of Lavoisier. The Rust
workspace stays the shipped `lav` binary until a later stage reaches parity.

L1 ports:

- `Lvz.Protocol` — the `lvz-protocol` types and pure functions
- TOML config loading (`lavoisier.example.toml` shape, deny unknown fields)
- CLI argument parsing, env overrides, and config merge

Provider clients, tools, and the agent loop are later stages. After a
successful parse the L1 binary exits 1 and says so.

## Build

brooks must be checked out at the pin in `BROOKS_PIN`
(`e83f7d9b4c5c568f1aac4aa0bfbcde415654d0cb`) and built with its own
`scripts/build.sh` (GHC 9.4.7, cabal, Rust 1.100.1).

```sh
BROOKS_ROOT=/path/to/brooks hs/scripts/build.sh
BROOKS_ROOT=/path/to/brooks hs/scripts/test.sh
```

The compiler resolves `Lvz.*` from `hs/src` and brooks `lib/` from the
brooks working directory.

See `DIFFERENCES.md` for behaviour that does not match the Rust CLI.
