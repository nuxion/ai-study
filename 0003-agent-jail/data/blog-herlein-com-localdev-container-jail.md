# Putting Claude in Container Jail: My localdev Setup

Source: https://blog.herlein.com/post/localdev-container-jail/
Date: 07 Dec 2025

## Summary

The author built [localdev](https://github.com/gherlein/localdev) - a containerized development environment for running Claude Code CLI and other AI assistants in "dangerous mode" (full permissions) without risking the host system.

## Key Points

### Why Podman over Docker
- Rootless by default — no daemon running as root
- Better security model with user namespaces
- Drop-in Docker compatibility
- No daemon required

### Container Contents
- Full dev toolchain: Go, Node.js, Python 3, Java
- Dev tools: Git, GitHub CLI, Podman-in-Podman
- AI Assistants: Claude Code CLI, GitHub Copilot CLI
- Aliases: `clauded="claude --dangerously-skip-permissions"`

### Mount Strategy
- `/<project-name>/` → current working directory (read-write)
- `/claude/` → host's `~/.claude` directory (read-write)
- `/external/<name>/` → external directories (read-only)
- Read-only mounts are crucial for reference code

### Security Model
- **Filesystem**: Only mounted directories are accessible
- **Network**: Isolated container networking
- **User**: Non-root `developer` account inside the container
- **User namespaces**: `--userns=keep-id` maintains proper file ownership
- **Read-only mounts**: External directories protected from modification

Author notes: "This isn't a VM – a determined attacker could probably escape. But for protecting yourself from AI oopsies? It's more than enough."

### Best Practices
1. Mount only what you need — don't mount home dir or `~/.ssh`
2. Use read-only mounts for reference code
3. Commit constantly — git is the real safety net
4. Rebuild often — containers are cheap
5. Keep secrets out — no API keys or credentials mounted

### Performance
- First run: 30-60 seconds (namespace setup, overlay filesystem, device permissions)
- Subsequent runs: much faster

### Git as Safety Net
- Commit early, commit often
- Before AI sessions: ensure clean state
- After changes: review, test, commit
- If things go wrong: `git diff`, `git checkout .`
