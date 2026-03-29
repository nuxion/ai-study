# Open Questions — AI Agent Jail

## Needs Research

1. **Lightweight network filtering without containers** — Can we add per-host egress control on top of bwrap/ai-jail without Sandcat's full Docker+mitmproxy+WireGuard stack? Candidates: Landlock V4 network rules (kernel 6.5+), eBPF TC/XDP filters scoped to the sandbox cgroup, nftables with cgroup matching. None of these have been tested in the AI agent sandbox context.

2. **Credential passing without environment variables** — ai-jail inherits the shell environment, which means any exported API keys are visible to the agent and potentially exfiltrable. Sandcat's proxy-level substitution solves this but requires the full mitmproxy stack. Is there a lighter mechanism? (Possible: Unix domain socket credential broker, kernel keyring, tmpfs-backed secret files injected after sandbox creation.)

3. **Agent-specific IPC escape vectors** — Each AI agent communicates with its backend differently (WebSocket, HTTP, Unix sockets). Need to audit whether these IPC channels could be used to exfiltrate data or escape the sandbox. Particularly relevant: Claude Code's communication with the Anthropic API — if the sandbox allows this connection (which it must for the agent to work), it's also a potential exfiltration channel.

## Needs Testing

4. **Kernel version compatibility matrix** — Landlock V1 (5.13+), V2 (5.19+), V3 (6.2+), V4 (6.5+). What's the actual minimum we should target? Most rolling-release distros (Arch, Fedora) are on 6.x, but Ubuntu LTS 22.04 ships 5.15 (V1 only). Need to verify graceful degradation on each version.

5. **inotify through bwrap bind-mounts** — Dev workflows rely on filesystem watchers. Does bwrap's mount namespace break inotify on bind-mounted project directories? Preliminary expectation: no (bind-mounts preserve inotify), but needs confirmation with common tools (nodemon, cargo-watch, pytest-watch).

6. **Docker-in-sandbox safety** — ai-jail auto-mounts `/var/run/docker.sock` when it exists. This effectively gives the agent root access to the host via Docker. Need to evaluate: is there a safe way to expose Docker build capabilities without full socket access? (Possible: Podman rootless, buildah, or a Docker proxy that filters allowed commands.)

## Needs User Input

7. **IDE integration preference** — Do you primarily use Claude Code from the terminal, or from VS Code? If VS Code, the Sandcat devcontainer approach may be worth the complexity. If terminal-only, ai-jail is the clear winner.

8. **Network restriction strictness** — Is full network isolation (`--unshare-net` / lockdown) acceptable for your workflow, or do you need the agent to access the internet (npm install, pip install, API calls)? This decision drives whether we need the network proxy layer.

9. **Which agents to support** — The sandbox should work with Claude Code, but do you also need Codex, OpenCode, Copilot, or others? Each has different filesystem and network access patterns.

10. **Trust level of workloads** — Are you only running agents on your own code (medium trust), or also on untrusted/third-party code (low trust)? This determines whether ai-jail's default mode is sufficient or if lockdown mode should be the default.
