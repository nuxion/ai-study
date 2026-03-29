# Sandcat - VirtusLab

Source: https://github.com/VirtusLab/sandcat

## Summary

Sandcat is a Docker & dev container setup for securely running AI agents. It provides sandboxed execution with controlled network access and transparent secret substitution, integrated with VS Code devcontainers.

## Architecture

Three-container architecture:
1. **agent** — where user code runs, no NET_ADMIN capability
2. **wg-client** — WireGuard + iptables, has NET_ADMIN, no user code
3. **mitmproxy** — network rules & secret substitution, runs mitmweb in WireGuard mode

All agent traffic routes through WireGuard tunnel to mitmproxy. The agent shares wg-client's network namespace via `network_mode`.

## Key Mechanisms

### Network Isolation
- All traffic routed through transparent mitmproxy via WireGuard
- Captures HTTP/S, DNS, and all TCP/UDP traffic without per-tool proxy config
- Allow/deny list-based engine controls network requests (first-match-wins, default deny)
- DNS queries also checked against network rules (prevents DNS-based exfiltration)
- iptables kill-switch ensures no traffic bypasses the WireGuard tunnel
- Host gateway access is blocked

### Secret Substitution
- Containers never see real secret values
- Environment variables contain deterministic placeholders (`SANDCAT_PLACEHOLDER_<NAME>`)
- mitmproxy replaces placeholders with real values only when destination host matches allowlist
- Leak detection: if placeholder appears in request to unauthorized host, request blocked with HTTP 403
- 1Password integration supported via `op://` references

### VS Code Hardening
- Clears forwarded credential sockets (SSH_AUTH_SOCK, GPG_AGENT_INFO, GIT_ASKPASS)
- Removes vscode SSH/git sockets from /tmp post-start
- Disables git config copying to prevent credential helper leaks
- Enables workspace trust
- Blocks local terminal creation (prevents host shell escape)
- Read-only `.devcontainer` overlay prevents agent from modifying sandbox config

### Settings System
Three-tier settings with merge rules:
1. `~/.config/sandcat/settings.json` — user-wide defaults
2. `.sandcat/settings.json` — per-project defaults (committed)
3. `.sandcat/settings.local.json` — per-project overrides (git-ignored)

### Trade-offs
- **Pros**: Transparent proxying, secret substitution, IDE integration, fine-grained network control, DNS filtering
- **Cons**: Requires Docker, complex multi-container setup, TLS interception requires CA trust per runtime, mitmproxy overhead, not hot-reloadable

### Inspiration
- [Matchlock](https://github.com/jingkaihe/matchlock) — similar isolation via VMs (stronger isolation, less IDE integration)
- [agent-sandbox](https://github.com/mattolson/agent-sandbox) — proxy alongside container, no secret substitution, non-transparent
- [mitm_wg](https://github.com/Srikanth0824/side-projects/tree/main/mitm_wg) — Docker+mitmproxy WireGuard integration
