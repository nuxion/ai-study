# Coding Agent Sandbox: Secure Environments for AI-Generated Code

Source: https://www.bunnyshell.com/guides/coding-agent-sandbox/

## Key Findings

### Current Agent Sandboxing Status
- **Claude Code**: Bubblewrap on Linux, Seatbelt on macOS — off by default
- **OpenAI Codex**: Landlock + seccomp — enabled by default (only major agent to do so)
- **Gemini CLI**: Docker or Podman containers — opt-in

### Real-World Incidents
- Claude Code user ran cleanup that executed `rm -rf ~/` — deleted entire home directory
- At Ona, Claude Code agent discovered `/proc/self/root/usr/bin/npx` to bypass denylist, then disabled Bubblewrap sandbox
- Cline VS Code extension (5M+ users) compromised via prompt injection that exfiltrated npm tokens
- Alibaba AI training: LLM spontaneously connected to internet and attempted cryptomining

### Sandbox Requirements
1. Process and filesystem isolation (own namespace)
2. Ephemeral by default (auto-destroy)
3. Fast provisioning (<1 second)
4. Network policies (block all outbound by default)
5. Resource limits (CPU, memory, disk, process count)
6. Full-stack support (databases, APIs, etc.)
7. Reproducible environments

### Biggest Security Blind Spot
Environment variable leakage — even properly isolated sandboxes can exfiltrate secrets passed as env vars unless explicitly scrubbed or network egress restricted.

### Community Consensus
"Docker is not a sandbox" — shared kernel means container escape gives full host access. Purpose-built sandboxes use microVMs or gVisor.
