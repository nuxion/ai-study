# OpenAI Codex Linux Sandbox

Source: https://github.com/openai/codex/blob/main/codex-rs/linux-sandbox/README.md

## Summary

Codex CLI's Linux sandbox uses bubblewrap as the default filesystem sandbox pipeline, with a legacy Landlock fallback. Written in Rust.

## Key Mechanisms

### Bubblewrap Pipeline (Default)
- `--ro-bind / /` makes filesystem read-only by default
- Writable roots layered with `--bind <root> <root>`
- Protected subpaths (`.git`, `.codex`) re-applied as read-only
- `--unshare-user` isolates user namespace
- `--unshare-pid` isolates PID namespace
- `--unshare-net` isolates network when restricted without proxy
- `--proc /proc` mounts fresh proc
- `PR_SET_NO_NEW_PRIVS` applied in-process
- seccomp network filter applied in-process

### Landlock Fallback (Legacy)
- Available via `features.use_legacy_landlock = true`
- Used only when split filesystem policy is sandbox-equivalent to legacy model
- Filesystem + mount protections

### Managed Proxy Mode
- Uses `--unshare-net` plus internal TCP->UDS->TCP routing bridge
- After bridge is live, seccomp blocks new AF_UNIX/socketpair creation
- Tool traffic reaches only configured proxy endpoints

### System bwrap Detection
- Prefers system `bwrap` on PATH (outside CWD)
- Falls back to vendored bubblewrap if missing
- Compatibility path for old bwrap without `--argv0`

## Sandboxing is enabled by default — the only major coding agent to do so.
