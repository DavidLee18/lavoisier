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
`scripts/build.sh` (GHC 9.4.7, cabal-install 3.10.3.0, Rust 1.100.1).

```sh
BROOKS_ROOT=/path/to/brooks hs/scripts/build.sh
BROOKS_ROOT=/path/to/brooks hs/scripts/test.sh
```

The compiler resolves `Lvz.*` from `hs/src` and brooks `lib/` from the
brooks working directory.

See `DIFFERENCES.md` for behaviour that does not match the Rust CLI.

## GitHub Actions

`.github/workflows/hs.yml` clones `davidlee18/brooks` over SSH at the
pin above. The job needs the repository secret `BROOKS_ORIGIN_SSH_KEY`.

Sir's setup:

1. Generate an ed25519 key with an empty passphrase. Origin's git docs
   register an account public key; they do not document a post-quantum
   user-key type.
   `ssh-keygen -t ed25519 -f brooks_origin_ci -N '' -C lavoisier-hs-ci`
2. Register the public key on the Origin account that can read
   `davidlee18/brooks`:
   `origin ssh-key add brooks_origin_ci.pub -t lavoisier-hs-ci`
   Docs: https://docs.grok.com/build/agents-window/origin/git.md and
   https://docs.grok.com/build/agents-window/origin/cli/reference/commands.md#ssh-keys
3. On GitHub, open `DavidLee18/lavoisier` → Settings → Secrets and
   variables → Actions → New repository secret. Name:
   `BROOKS_ORIGIN_SSH_KEY`. Value: the private key file contents.

The workflow installs GHC 9.4.7 and cabal-install 3.10.3.0 with
`haskell-actions/setup` pinned to
`9f3ac506801e8cf9661c4418b85eac599d33e426` (v2.13.1). ubuntu-24.04
runners preinstall GHC 9.14.1 and cabal 3.18.2.0, and brooks-hs
custom-setup requires Cabal `< 3.16`.

The clone step runs in `debian:trixie` pinned by digest
`sha256:db311a288aef4e4e0a3c2c1de9a948150774c7a16ac449fc117c899faff8902c`
so OpenSSH is new enough for `KexAlgorithms=mlkem768x25519-sha256`
alone. The Origin host key is pinned from
https://docs.grok.com/build/agents-window/origin/git.md
(`SHA256:EgIVKsf8fXGd7oj12nE0juHrGGPU8QLVfpGM3ymunGM`).
