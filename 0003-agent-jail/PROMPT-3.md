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

## Requirements

- Must work on Linux kernel 5.10+ (degrade gracefully on older kernels)
- No root required
- Support these commands: `agent-jail.sh [OPTIONS] <project-dir> [-- <command>]`
- Default command: `bash`
- Flags: `--browser`, `--lockdown` (read-only project, no network), `--net-limit` (start tinyproxy egress proxy), `--allow-host <pattern>` (extend proxy allowlist, implies `--net-limit`), `--env <VAR>` (forward specific env var), `--dry-run` (print bwrap command without executing)
- Include a `--help` flag with usage summary
- Add comments explaining each bwrap flag's purpose

## Deliverables

Write everything to `JAIL-IMPLEMENTATION.md`:

1. **The complete `agent-jail.sh` script** — ready to `chmod +x` and run
2. **Usage examples** — common workflows (Claude Code, Codex, browser-tool, lockdown mode)
3. **Dependency checklist** — what must be installed (`bubblewrap`, `tinyproxy`, `prlimit`)
4. **Known limitations** — what this does NOT protect against (reference JAIL.md threat model)
5. **Future improvements** — Landlock helper, slirp4netns enforced proxy, seccomp filter (reference BWRAP-HARDENING.md summary table)
