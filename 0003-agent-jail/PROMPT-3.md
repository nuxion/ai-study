You are a Software Engineer implementing a production-ready sandbox script for AI coding agents.

## Context

This is the implementation phase. All research is done:
- **JAIL.md** — threat model, architecture (5 defense layers), and prior art
- **SANDBOX-COMPAT.md** — browser-tool compatibility, env var handling, threat model comparison
- **BWRAP-HARDENING.md** — resource limits, network filtering, escape hardening, seccomp compatibility, Landlock helper, tinyproxy integration

We are implementing **Option B: Custom bubblewrap wrapper script**, with the hardening layers from BWRAP-HARDENING.md applied in the recommended incremental order.

## Task

Write a complete, usable `agent-jail.sh` script and its supporting files. The script must be self-contained (copy into any project and run) with the following layers enabled:

### Layer 1: Namespace Isolation (bwrap)
- `--ro-bind / /` as base, project dir read-write, `$HOME` as tmpfs with selective dotfile layering
- `--unshare-pid --unshare-uts --unshare-ipc`
- `--die-with-parent --new-session`
- Sensitive dirs never writable: `.ssh`, `.gnupg`, `.aws`
- AI tool dirs writable: `.claude`, `.codex`
- Sandbox escape hardening — apply these mitigations:
  - `--tmpfs /tmp` (not host bind — prevents symlink race / TOCTOU during mount setup)
  - `--new-session` (prevents TIOCSTI terminal injection, detaches controlling terminal)
  - `--proc /proc` (fresh procfs scoped to PID namespace — `/proc/self/root` points to sandbox root, not host)
  - `/sys` must be read-only or not mounted (writable `/sys/firmware/efi/efivars` can brick UEFI, `/sys/fs/cgroup` can escape cgroup)
  - Do NOT mask `/proc/self/exe` (Node.js and Python depend on it). `/proc/self/root` masking is unnecessary when mount namespace is correctly configured.
  - Abstract Unix sockets are exposed if network namespace is shared — document this as a known limitation

### Layer 2: Environment Control
- `--clearenv` with explicit `--setenv` allowlist
- Accept a list of env vars to forward (e.g., `ANTHROPIC_API_KEY`) via CLI argument or config file
- Never forward `AWS_SECRET_ACCESS_KEY`, `SSH_AUTH_SOCK`, `GPG_AGENT_INFO` even if present

### Layer 3: Resource Limits
- `prlimit --nproc=4096 --nofile=65536 --core=0`
- `systemd-run --user --scope` for cgroup memory limits, with graceful fallback if unavailable

### Layer 4: Advisory Network Proxy (tinyproxy) (optional, flag-gated)
- When `--net-limit` flag is passed, use Tinyproxy
- Auto-start tinyproxy with `FilterDefaultDeny Yes` and a configurable hostname allowlist
- Set `http_proxy`/`https_proxy` inside the sandbox
- Default allowlist: `api.anthropic.com`, `github.com`, `*.githubusercontent.com`, `registry.npmjs.org`, `pypi.org`, `files.pythonhosted.org`
- Allow user to extend the allowlist via CLI flag or config file
- Clean shutdown of tinyproxy on exit (trap)

### Layer 5 (optional, flag-gated): Headless Browser Support
- When `--browser` flag is passed: mount `/dev/shm`, Playwright cache (`~/.cache/ms-playwright`), and set `PLAYWRIGHT_CHROMIUM_SANDBOX=0`

### Layer 6: seccomp-bpf Filter
Add a seccomp filter via bwrap's `--seccomp` flag that blocks dangerous syscalls. Use these rules:
- **Block with EPERM**: `ptrace`, `bpf`, `init_module`, `finit_module`, `delete_module`, `kexec_load`, `kexec_file_load`, `mount`, `umount2`, `pivot_root`, `swapon`, `swapoff`, `reboot`, `settimeofday`, `clock_settime`, `acct`, `quotactl`, `add_key`, `request_key`, `keyctl`, `unshare`, `setns`, `perf_event_open`, `kcmp`, `userfaultfd`, `io_uring_setup`, `io_uring_enter`, `io_uring_register`
- **Block `clone` with namespace flags** (`CLONE_NEWUSER`, `CLONE_NEWPID`, `CLONE_NEWNET`, `CLONE_NEWNS`): use argument inspection, allow `clone()` with standard flags (threads, fork)
- **Block `clone3` with ENOSYS** (not EPERM): glibc 2.34+ must fall back to `clone()`, returning EPERM breaks all process spawning
- **Allow everything else** (default allow policy)

Seccomp compatibility (inform users in `--help` or docs):
- Breaks: Chromium (needs `--no-sandbox` / `PLAYWRIGHT_CHROMIUM_SANDBOX=0`, already handled by `--browser`), Docker/Podman (fundamentally incompatible), debuggers (`strace`, `gdb` — ptrace intentionally blocked)
- Works fine: git, Node.js, Python, compilers, shells, cargo/npm/pip, curl/wget, make/cmake

Provide a `--no-seccomp` flag to disable for debugging use cases.

## Requirements

- Must work on Linux kernel 5.10+ (degrade gracefully on older kernels)
- No root required
- Support these commands: `agent-jail.sh [OPTIONS] <project-dir> [-- <command>]`
- Default command: `bash`
- Flags: `--browser`, `--lockdown` (read-only project, no network), `--net-limit` (start tinyproxy egress proxy), `--allow-host <pattern>` (extend proxy allowlist, implies `--net-limit`), `--env <VAR>` (forward specific env var), `--dry-run` (print bwrap command without executing), `--no-seccomp` (disable seccomp filter for debugging)
- Include a `--help` flag with usage summary
- Add comments explaining each bwrap flag's purpose

## Deliverables

Write everything to `JAIL-IMPLEMENTATION.md`:

1. **The complete `agent-jail.sh` script** — ready to `chmod +x` and run
2. **Usage examples** — common workflows (Claude Code, Codex, browser-tool, lockdown mode)
3. **Dependency checklist** — what must be installed (`bubblewrap`, `tinyproxy`, `prlimit`)
4. **Known limitations** — what this does NOT protect against (reference JAIL.md threat model)
5. **Future improvements** — Landlock helper, slirp4netns enforced proxy (reference BWRAP-HARDENING.md summary table)
6. Update all tables, version numbers, and documentation in `JAIL-IMPLEMENTATION.md` to reflect the changes made by this prompt
7. **A `tiny-jail.sh` script** — a minimal, easy-to-read alternative (~30-40 lines) for users who want to understand the sandbox without the full feature set. It should include only:
   - `bwrap` with `--ro-bind / /`, project dir writable, `$HOME` tmpfs, `--unshare-pid --unshare-uts --unshare-ipc`, `--die-with-parent --new-session`
   - `--clearenv` with `HOME`, `PATH`, `TERM`, `HOSTNAME` set
   - `prlimit --nproc=4096 --nofile=65536 --core=0` wrapping the bwrap call
   - Accept one argument (project dir) and an optional command after `--`
   - No proxy, no browser support, no seccomp, no systemd-run — just the core sandbox
   - Heavily commented so each line is self-explanatory
