You are a Security Engineer implementing a production-ready sandbox for AI coding agents on Linux.

## Context

This is the implementation phase. All research and design is complete:
- **JAIL.md** — threat model, architecture (6 defense layers), prior art
- **SANDBOX-COMPAT.md** — browser-tool compatibility, env var handling
- **BWRAP-HARDENING.md** — resource limits, network filtering, escape hardening, seccomp, Landlock, tinyproxy

We are implementing **Option B: Custom bubblewrap wrapper script** with all 6 hardening layers from BWRAP-HARDENING.md.

## Architecture Summary

The script layers defenses incrementally. Reference the research docs for rationale — do not invent new designs, implement what was decided:

| Layer | Mechanism | Flag-gated? |
|---|---|---|
| 1. Filesystem & namespace isolation | bwrap (`--ro-bind / /`, project dir rw, `$HOME` tmpfs, `--unshare-pid/uts/ipc`, escape hardening) | No |
| 2. Environment control | `--clearenv` + explicit `--setenv` allowlist + blocklist | No |
| 3. Resource limits | `prlimit` + `systemd-run --user --scope` (graceful fallback) | No |
| 4. Advisory network proxy | tinyproxy with `FilterDefaultDeny` + hostname allowlist | `--net-limit` |
| 5. Browser support | `/dev/shm`, Playwright cache, `PLAYWRIGHT_CHROMIUM_SANDBOX=0` | `--browser` |
| 6. Seccomp-bpf | Block dangerous syscalls via `--seccomp` fd | Default on, `--no-seccomp` to disable |

### Seccomp policy (Layer 6)

Generate a BPF binary (x86_64, default-allow) passed to bwrap via `--seccomp FD`:
- **Kill**: `ptrace`, `bpf`, `mount`, `umount2`, `pivot_root`, `unshare`, `setns`, `init_module`, `finit_module`, `delete_module`, `kexec_load`, `kexec_file_load`, `reboot`, `swapon`, `swapoff`, `settimeofday`, `clock_settime`, `acct`, `quotactl`, `add_key`, `request_key`, `keyctl`, `perf_event_open`, `kcmp`, `userfaultfd`, `io_uring_setup`, `io_uring_enter`, `io_uring_register`
- **`clone3` → ENOSYS** (not EPERM/KILL): forces glibc 2.34+ to fall back to `clone()`, which works fine. Returning EPERM would break all process spawning.
- **Allow everything else**

Compatibility notes for `--help`:
- Breaks: strace/gdb (ptrace blocked), Docker/Podman (mount/unshare blocked)
- Works: git, python, node, compilers, shells, cargo/npm/pip, curl, make
- Chromium needs `--browser` flag (handled by Layer 5)

## CLI Interface

```
agent-jail.sh [OPTIONS] [<project-dir>] [-- <command> [args...]]
```

`<project-dir>` is optional — defaults to the current working directory (`pwd`).

| Flag | Effect |
|---|---|
| `--browser` | Enable Layer 5 (browser support) |
| `--lockdown` | Read-only project dir + `--unshare-net` (full network isolation) |
| `--net-limit` | Enable Layer 4 (tinyproxy egress proxy) |
| `--allow-host PAT` | Add regex to proxy allowlist (implies `--net-limit`) |
| `--env VAR` | Forward env var into sandbox (blocked: `AWS_SECRET_ACCESS_KEY`, `SSH_AUTH_SOCK`, `GPG_AGENT_INFO`, `GIT_ASKPASS`) |
| `--no-seccomp` | Disable Layer 6 (for debugging with strace/gdb) |
| `--dry-run` | Print the full command without executing |
| `--help` | Usage summary with seccomp compatibility notes |

Default command: `bash`. Default project dir: `pwd`. No root required. Linux kernel 5.10+.

## Deliverables

### 1. `agent-jail.sh`
The complete script — self-contained, `chmod +x` and run. Comments should explain *why* each bwrap flag exists, not just what it does.

### 2. `tiny-jail.sh`
A minimal (~50 lines), heavily commented alternative for understanding the core sandbox. Includes:
- Namespace isolation (bwrap: `--ro-bind / /`, project dir rw, `$HOME` tmpfs, `--unshare-pid/uts/ipc`, `--die-with-parent`, `--new-session`)
- Environment control (`--clearenv` + `HOME`, `PATH`, `TERM`, `HOSTNAME`)
- Resource limits (`prlimit --nproc=4096 --nofile=65536 --core=0`)
- cgroup memory limits via `systemd-run` with graceful fallback
- No proxy, no browser, no seccomp
- `<project-dir>` optional, defaults to `pwd`

### 3. `JAIL-IMPLEMENTATION.md`
Documentation covering:
- Both scripts embedded as fenced code blocks (for reference alongside the `.sh` files)
- A line-by-line explanation table for `tiny-jail.sh`
- Usage examples: Claude Code, Codex, browser-tool, lockdown, debug, dry-run, multiple env vars
- Dependency checklist with install commands and verification script
- Known limitations mapped to the JAIL.md threat model
- Future improvements: Landlock helper, slirp4netns enforced proxy (reference BWRAP-HARDENING.md)
- Hardening layer summary table with status and threat coverage

### 4. File extraction
Write `agent-jail.sh` and `tiny-jail.sh` as standalone executable scripts (not only embedded in the markdown).

## Guidelines

- Read the research docs before writing — do not re-derive decisions that are already settled.
- The scripts must be identical in the `.sh` files and in `JAIL-IMPLEMENTATION.md`.
- Prefer clarity over cleverness. A developer should understand the sandbox by reading `tiny-jail.sh` in 5 minutes.
- Update all version numbers, line counts, and tables in `JAIL-IMPLEMENTATION.md` to match the final scripts.
