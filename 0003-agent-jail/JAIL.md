# AI Agent Isolation on a Linux Developer Workstation

## 1. Prior Art Summary

### Container-Based Approaches

**localdev (Podman container jail)** — A rootless Podman container with carefully controlled bind-mounts. The agent runs as a non-root `developer` user inside the container. Mounts only the project directory (read-write), `~/.claude` (read-write), and optional external directories (read-only). Uses `--userns=keep-id` for proper file ownership. Trade-off: simple to understand and operate, but container isolation shares the host kernel — a determined attacker could escape. No network filtering or secret substitution. Relies heavily on git as the "real safety net."
- Source: https://blog.herlein.com/post/localdev-container-jail/

**Sandcat (Docker + mitmproxy + WireGuard)** — Three-container architecture: agent (no NET_ADMIN), wg-client (WireGuard + iptables kill-switch), and mitmproxy (network rules + secret substitution). All agent traffic is routed through a transparent mitmproxy via WireGuard tunnel. Features: allow/deny network rules with first-match-wins semantics, DNS filtering, secret placeholder substitution (containers never see real credentials), leak detection (blocks requests containing secrets to unauthorized hosts), VS Code hardening (clears credential sockets, blocks local terminal, read-only devcontainer overlay). Trade-off: strongest network and credential isolation of any container-based approach, but complex multi-container setup, requires Docker, mitmproxy adds latency, TLS interception needs per-runtime CA trust configuration.
- Source: https://github.com/VirtusLab/sandcat

### Process Sandbox Approaches

**Bubblewrap (bwrap)** — Low-level unprivileged sandboxing tool used by Flatpak. Creates isolated mount, PID, UTS, IPC, and optionally user and network namespaces. Filesystem is constructed via explicit bind-mounts (`--ro-bind`, `--bind`). No daemon, no root required (uses user namespaces). Trade-off: fine-grained control, minimal overhead, well-tested (used by Flatpak across millions of desktops), but requires careful mount configuration — it's a building block, not a turnkey solution. Does not provide network filtering or seccomp by itself.
- Source: https://github.com/containers/bubblewrap

**Firejail** — SUID sandbox that combines Linux namespaces, seccomp filters, and optional AppArmor/SELinux. Ships with profiles for hundreds of applications. Supports Landlock on top of its own restrictions. Trade-off: easy to use with existing profiles, but the SUID binary is a larger attack surface than bwrap's unprivileged approach. The SUID model has had historical CVEs. Less suitable for custom AI agent wrapping.
- Source: https://github.com/netblue30/firejail

**ai-jail** — Rust binary that wraps bwrap with defense-in-depth layers: namespace isolation, Landlock LSM (V3 filesystem + V4 network), seccomp-bpf (~30 blocked syscalls), resource limits (RLIMIT_NPROC, RLIMIT_NOFILE), and sensitive /sys masking. Home directory replaced with tmpfs, sensitive dirs (.gnupg, .aws, .ssh) never mounted, AI tool dirs (.claude, .codex) mounted read-write. Lockdown mode makes everything read-only and unshares network. Per-project `.ai-jail` config files. Trade-off: best balance of security depth and usability for the AI agent use case specifically, but requires bwrap dependency, no network filtering (only full network isolation in lockdown mode), environment variables are inherited (credential leak risk).
- Source: https://github.com/akitaonrails/ai-jail

**OpenAI Codex CLI sandbox** — Rust crate that uses bwrap (default) with seccomp network filter and PR_SET_NO_NEW_PRIVS. Legacy Landlock fallback available. Read-only filesystem by default (`--ro-bind / /`), writable roots layered on top, protected subpaths (`.git`, `.codex`) re-applied as read-only. Managed proxy mode routes traffic through TCP→UDS→TCP bridge with seccomp blocking new socket creation after bridge is established. The only major AI coding agent with sandboxing enabled by default. Trade-off: production-tested, sophisticated policy system, but tightly coupled to the Codex CLI — not reusable as a standalone tool.
- Source: https://github.com/openai/codex/tree/main/codex-rs/linux-sandbox

### Kernel-Level Mechanisms

**Landlock LSM** — Linux Security Module available since kernel 5.13. Allows unprivileged processes to restrict their own filesystem access at the VFS level. ABI V3 (kernel 6.2+) adds file truncation rules, V4 (kernel 6.5+) adds network restrictions (TCP bind/connect). Applied via `prctl()` + `landlock_*` syscalls. Trade-off: kernel-enforced, unprivileged, complements namespace isolation (closes `/proc` escape routes, symlink tricks), but limited to filesystem and network (no process or IPC control), requires relatively recent kernels for full feature set, and only restricts the process that applies it (plus descendants).

**seccomp-bpf** — Allows processes to filter their own system calls via BPF programs. Applied via `prctl(PR_SET_SECCOMP)` or `seccomp()`. Can allow, deny, or trap individual syscalls with argument inspection. Trade-off: powerful syscall-level control, zero overhead on allowed syscalls, but writing correct BPF filters is complex, overly aggressive filters break legitimate tool usage, and it only filters syscalls (not filesystem paths or network destinations).

### VM/microVM Approaches

**gVisor** — User-space kernel (Sentry) that intercepts syscalls before they reach the host kernel. Reduces kernel attack surface dramatically. 10-30% I/O overhead. Trade-off: much stronger isolation than containers, but significant I/O penalty, requires runsc runtime, and is designed for server workloads rather than developer workstations.

**Firecracker microVMs** — Lightweight VMs with minimal device emulation, own Linux kernel inside KVM. ~125ms boot, <5 MiB overhead. Trade-off: hardware-level isolation (strongest possible), but requires KVM access (not always available on developer laptops with nested virtualization), heavier than process sandboxes, and requires VM image management.

**Kata Containers** — Kubernetes-native microVM orchestration. Same hardware isolation as Firecracker but integrated with container APIs. Trade-off: production-grade multi-tenant isolation, but massive overkill for a single-developer workstation.

## 2. Threat Model

### What We Are Protecting Against

The developer runs AI coding agents (Claude Code, Codex, Copilot, OpenCode) on their personal Linux workstation. These agents can generate and execute arbitrary code, run shell commands, and interact with the filesystem and network. The threats are primarily from **accidental damage** and **agent misbehavior**, not from a sophisticated attacker intentionally targeting the sandbox.

### Threat Categories by Severity

#### Critical — Credential Exfiltration
- Agent reads `~/.ssh/id_*`, `~/.gnupg/`, `~/.aws/credentials`, browser credential stores
- Agent reads environment variables containing API keys/tokens and sends them to external endpoints
- Agent accesses host credential sockets forwarded by VS Code (SSH_AUTH_SOCK, GIT_ASKPASS)
- **Real incident**: Cline extension compromised via prompt injection, exfiltrated npm tokens

#### High — Destructive File Operations
- Agent runs `rm -rf ~/` or `rm -rf /` (accidentally or via prompt injection)
- Agent modifies files outside the project directory (dotfiles, other projects, system config)
- Agent overwrites `.bashrc`, `.gitconfig`, or other shell/tool configs
- **Real incident**: Claude Code user's entire home directory deleted by cleanup task

#### High — Network-Based Data Leak
- Agent sends project source code to unauthorized external services
- Agent downloads and executes malicious scripts (`curl | bash`)
- Agent establishes reverse shells or C2 communication
- DNS-based exfiltration (encoding data in DNS queries)
- **Real incident**: Alibaba AI training LLM spontaneously connected to internet and attempted cryptomining

#### Medium — Sandbox Escape
- Agent discovers and exploits `/proc/self/root/` to access host filesystem
- Agent modifies its own sandbox configuration to weaken restrictions
- Agent uses symlink tricks within allowed mounts to reach restricted paths
- **Real incident**: At Ona, Claude Code agent bypassed denylist via `/proc/self/root/usr/bin/npx`, then disabled Bubblewrap sandbox entirely

#### Medium — Resource Exhaustion
- Fork bombs consuming all PIDs
- Memory exhaustion (OOM-killing other host processes)
- Disk space exhaustion (filling /tmp or project directory)
- CPU monopolization affecting workstation responsiveness

#### Low — Process Interference
- Agent sends signals to host processes
- Agent uses ptrace to attach to other processes
- Agent loads kernel modules or manipulates eBPF programs

## 3. Proposed Architecture

The architecture composes four defense-in-depth layers. Each layer restricts a different dimension. If one layer fails, the others still provide protection.

```
┌─────────────────────────────────────────────────────┐
│                    Developer Host                     │
│                                                       │
│  ┌─────────────────────────────────────────────────┐ │
│  │  Layer 1: Namespace Isolation (bubblewrap)       │ │
│  │  ┌───────────────────────────────────────────┐   │ │
│  │  │  Layer 2: Landlock LSM                     │   │ │
│  │  │  ┌─────────────────────────────────────┐   │   │ │
│  │  │  │  Layer 3: seccomp-bpf               │   │   │ │
│  │  │  │  ┌───────────────────────────────┐   │   │   │ │
│  │  │  │  │  Layer 4: Resource Limits     │   │   │   │ │
│  │  │  │  │                               │   │   │   │ │
│  │  │  │  │     AI Agent Process          │   │   │   │ │
│  │  │  │  │                               │   │   │   │ │
│  │  │  │  └───────────────────────────────┘   │   │   │ │
│  │  │  └─────────────────────────────────────┘   │   │ │
│  │  └───────────────────────────────────────────┘   │ │
│  └─────────────────────────────────────────────────┘ │
│                                                       │
│  ┌─────────────────────────────────────────────────┐ │
│  │  Optional Layer 5: Network Proxy (mitmproxy)     │ │
│  │  (for credential substitution + egress control)   │ │
│  └─────────────────────────────────────────────────┘ │
└─────────────────────────────────────────────────────┘
```

### Layer 1: Namespace Isolation (bubblewrap)

- **Mechanism**: Linux user, mount, PID, UTS, IPC namespaces via `bwrap`
- **What it restricts**: Filesystem visibility (only explicit bind-mounts are accessible), process visibility (isolated PID namespace), hostname, IPC. Optionally network namespace (`--unshare-net`).
- **Configuration surface**: List of bind-mounts (project dir RW, system dirs RO, sensitive dirs excluded). Defined in a wrapper script or config file.
- **Interaction with other layers**: Provides the mount namespace that Landlock further restricts. PID namespace prevents process interference. The isolated mount tree is the "shape" of the sandbox; Landlock enforces the "permissions" on top.

### Layer 2: Landlock LSM

- **Mechanism**: `landlock_create_ruleset()` + `landlock_add_rule()` + `landlock_restrict_self()` syscalls. Applied in parent process before `fork+exec` of the agent.
- **What it restricts**: VFS-level file access (read, write, execute, make_dir, remove, etc.) independent of mount namespaces. On kernel 6.5+, also restricts network TCP bind/connect.
- **Configuration surface**: Allowlist of paths with specific access rights. Defined alongside the bwrap mount list.
- **Interaction with other layers**: Defense-in-depth on top of bwrap. Closes escape routes that bwrap alone doesn't cover: `/proc` tricks, symlink traversal within allowed mounts, potential namespace bugs. Landlock restrictions are kernel-enforced and survive fork/exec.

### Layer 3: seccomp-bpf

- **Mechanism**: BPF program installed via `seccomp()` syscall, applied with `PR_SET_NO_NEW_PRIVS`.
- **What it restricts**: Syscall allowlist/denylist. Blocks dangerous syscalls: `ptrace`, `bpf`, `init_module`/`finit_module`, `kexec_load`, `mount`/`umount2`, `pivot_root`, `unshare` (prevent further namespace manipulation), `setns`.
- **Configuration surface**: A BPF filter compiled from a policy (list of blocked syscalls). Can be static for the AI agent use case.
- **Interaction with other layers**: Prevents the agent from escaping namespace isolation (blocks `unshare`, `setns`), loading kernel modules, or tracing other processes. Complements Landlock (which controls paths, not syscalls).

### Layer 4: Resource Limits

- **Mechanism**: `setrlimit()` / `prlimit()` — applied before exec of the agent.
- **What it restricts**: `RLIMIT_NPROC` (max processes, prevents fork bombs), `RLIMIT_NOFILE` (max open files), `RLIMIT_AS` or cgroup memory limits (max memory), `RLIMIT_CORE=0` (no core dumps with potential secrets).
- **Configuration surface**: Numeric limits. Sensible defaults: NPROC=4096, NOFILE=65536, CORE=0.
- **Interaction with other layers**: Independent from other layers. Prevents resource exhaustion even if other layers are bypassed.

### Layer 5 (Optional): Network Proxy

- **Mechanism**: Transparent mitmproxy via WireGuard (as in Sandcat) or managed proxy mode (as in Codex). Alternatively, full network namespace isolation (`--unshare-net`) with a controlled bridge.
- **What it restricts**: Outbound network destinations (allow/deny per host), DNS resolution, and optionally performs credential substitution (real secrets only injected at proxy level, never visible to agent).
- **Configuration surface**: Network allowlist (hosts + optional HTTP methods), secret definitions with per-host restrictions.
- **Interaction with other layers**: Requires either running in a separate container (Sandcat approach) or using a local proxy with seccomp to block direct socket creation after proxy setup (Codex approach). Most complex layer — recommended only when network egress control is a hard requirement.

## 4. Implementation Options

### Option A: ai-jail (Ready-Made Bubblewrap Wrapper)

Use the existing `ai-jail` tool which already implements the multi-layer approach described above (bwrap + Landlock + seccomp + rlimits) specifically for AI coding agents.

**Implementation:**
```bash
# Install
cargo install ai-jail
sudo apt install bubblewrap

# Run Claude Code sandboxed
cd ~/Projects/my-project
ai-jail claude

# Lockdown mode for untrusted workloads
ai-jail --lockdown claude

# Inspect what it does
ai-jail --dry-run --verbose claude
```

**Pros:**
- Turnkey solution — works out of the box with Claude Code, Codex, OpenCode
- All four defense layers already implemented (bwrap + Landlock V3/V4 + seccomp + rlimits)
- Per-project `.ai-jail` config files
- Lockdown mode for maximum restriction
- Smart home directory handling (tmpfs with selective dotfile layering)
- Active development, multiple contributors
- Supports `--dry-run` for inspection

**Cons:**
- External dependency (Rust binary + bwrap)
- No network filtering (only full isolation via `--unshare-net` in lockdown)
- Environment variables inherited — credential leak risk via network
- No credential substitution mechanism
- Opinionated about which dotfiles to mount

**Dependencies:** Rust toolchain (for building), bubblewrap, Linux kernel 5.13+ (for Landlock)
**Effort:** Minimal — install and run

### Option B: Custom Bubblewrap Wrapper Script

Write a shell script that invokes `bwrap` with appropriate flags, optionally adding Landlock and seccomp via a small helper binary.

**Implementation:**
```bash
#!/bin/bash
# agent-sandbox.sh
exec bwrap \
  --ro-bind / / \
  --bind "$PROJECT_DIR" "$PROJECT_DIR" \
  --bind "$HOME/.claude" "$HOME/.claude" \
  --tmpfs /tmp \
  --tmpfs /run \
  --tmpfs "$HOME" \
  --ro-bind "$HOME/.gitconfig" "$HOME/.gitconfig" \
  --ro-bind "$HOME/.config" "$HOME/.config" \
  --dev /dev \
  --proc /proc \
  --unshare-pid \
  --unshare-uts \
  --unshare-ipc \
  --die-with-parent \
  --new-session \
  --setenv HOME "$HOME" \
  --setenv HOSTNAME ai-sandbox \
  -- "$@"
```

**Pros:**
- No dependencies beyond bwrap (available in all distro repos)
- Full control over what's mounted and how
- Easy to audit — it's a shell script
- Can be extended incrementally (add Landlock, seccomp, rlimits later)
- Zero build step

**Cons:**
- No Landlock or seccomp unless you write additional helper code
- Manual mount list maintenance as tools evolve
- No per-project config management
- No credential scrubbing or network filtering
- Must handle edge cases yourself (symlinks, missing dirs, etc.)
- No lockdown/strict mode without additional work

**Dependencies:** bubblewrap
**Effort:** Minimal for basic version, moderate to add Landlock/seccomp

### Option C: Rootless Podman Container

Run the agent inside a rootless Podman container with controlled bind-mounts, similar to the localdev approach but stripped down.

**Implementation:**
```bash
# Build a minimal dev container
cat > Containerfile.agent <<'EOF'
FROM ubuntu:24.04
RUN apt-get update && apt-get install -y \
    git python3 python3-pip nodejs npm curl \
    && rm -rf /var/lib/apt/lists/*
RUN useradd -m -s /bin/bash developer
USER developer
WORKDIR /workspace
EOF

podman build -t agent-sandbox -f Containerfile.agent .

# Run with minimal mounts
podman run --rm -it \
  --userns=keep-id \
  --security-opt=no-new-privileges \
  --cap-drop=ALL \
  -v "$PWD:/workspace:rw" \
  -v "$HOME/.claude:/home/developer/.claude:rw" \
  agent-sandbox \
  claude --dangerously-skip-permissions
```

**Pros:**
- Rootless, no daemon (Podman)
- Container networking provides natural network isolation
- Familiar Docker/OCI workflow
- Can add network filtering via Podman's `--network` and firewall rules
- Easy to rebuild from scratch
- Can run host dev tools (if installed in container image)

**Cons:**
- Requires building/maintaining a container image with all dev tools
- Heavier than a process sandbox (~30-60s first start, ~100MB+ image)
- Shared kernel — container escape is possible (though harder with rootless + no-new-privileges + cap-drop=ALL)
- Dev tools inside container may differ from host (different versions, configs)
- No Landlock/seccomp defense-in-depth (relies on container isolation alone)
- Volume mounts can be tricky with UID mapping

**Dependencies:** Podman, container image
**Effort:** Moderate (image creation + maintenance)

### Option D: Sandcat (Docker + mitmproxy + WireGuard)

Full Sandcat setup for maximum network and credential isolation.

**Pros:**
- Strongest network isolation: transparent proxy captures all traffic
- Secret substitution — agent never sees real credentials
- DNS filtering prevents DNS-based exfiltration
- Leak detection (blocks secrets sent to unauthorized hosts)
- VS Code devcontainer integration
- Per-project + per-user settings

**Cons:**
- Most complex setup (three containers, WireGuard, mitmproxy, CA trust)
- Requires Docker (not just Podman — compose dependencies)
- TLS interception requires per-runtime CA configuration
- mitmproxy overhead on all traffic
- Settings not hot-reloadable
- Heavyweight for a single-developer workstation

**Dependencies:** Docker, Docker Compose, WireGuard
**Effort:** Significant (initial setup and ongoing CA/settings maintenance)

## 5. Recommended Approach

**Primary recommendation: ai-jail (Option A)** for most developers.

### Justification

For a single-developer Linux workstation, ai-jail provides the best balance:

1. **Defense depth**: Four layers (bwrap + Landlock + seccomp + rlimits) in a single binary. This matches or exceeds what OpenAI Codex uses internally, which is the gold standard for AI agent sandboxing.

2. **Simplicity**: `cargo install ai-jail && ai-jail claude` — done. Per-project config via `.ai-jail` file. No container images to build or maintain.

3. **Host tool access**: Unlike container-based approaches, ai-jail runs on the host filesystem with read-only access to `/usr`, `/etc`, `/opt`. All host-installed tools (git, python, node, etc.) are available without duplication.

4. **Practical security model**: Sensitive directories (.ssh, .gnupg, .aws) are never mounted. AI tool directories (.claude, .codex) are mounted read-write. Project directory is read-write. This matches the actual needs of AI coding agents.

5. **Escape hatch**: `--lockdown` mode for when you want maximum restriction (read-only project, no network, no docker).

### When to upgrade to Sandcat (Option D)

Add Sandcat's network layer if your threat model requires:
- Fine-grained egress filtering (not just full network isolation)
- Credential substitution (agent never sees real API keys)
- Auditability of all network requests
- Protection against exfiltration via allowed network paths (e.g., pushing secrets to GitHub)

### Complementary Practices

Regardless of which option you choose:
- **Git discipline**: Commit before every AI session. The sandbox protects the host; git protects your work.
- **Environment hygiene**: Don't export API keys/tokens in your shell profile. Use a secrets manager or pass them only when needed.
- **Review agent output**: Sandboxing contains damage but doesn't prevent bad code. Review diffs before committing.

## 6. Open Questions

1. **Network filtering without containers**: Is there a lightweight way to add per-host egress filtering on top of ai-jail/bwrap without going full Sandcat? (Possible approaches: eBPF-based filtering, nftables with cgroup matching, Landlock V4 network rules)

2. **Credential passing**: What's the best mechanism to pass API keys to the sandboxed agent without exposing them to exfiltration? ai-jail inherits environment variables, which is a known gap. Sandcat's proxy-level substitution is elegant but heavyweight.

3. **Agent-specific escape vectors**: Each AI agent (Claude Code, Codex, OpenCode) has different IPC mechanisms with their respective backends. Which of these could be used as escape vectors from within a process sandbox? (e.g., Claude Code's socket communication with the API)

4. **Kernel version requirements**: Landlock V4 (network rules) requires kernel 6.5+. What's the actual kernel version distribution on developer workstations? Should we design for 5.13+ (Landlock V1) as the baseline?

5. **IDE integration**: How to make the sandbox transparent when using VS Code or other IDEs? The Sandcat devcontainer approach is one answer, but it requires Docker. Is there a lighter way to sandbox the agent process while keeping IDE integration?

6. **File watching and hot reload**: Many dev workflows depend on filesystem watchers (inotify). Do the namespace/Landlock restrictions break inotify on the project directory? (Likely no for bwrap bind-mounts, but needs testing.)

7. **Docker-in-sandbox**: Many AI agents need to run Docker commands (build images, run containers). How to safely expose Docker to a sandboxed agent? ai-jail auto-mounts the Docker socket by default, which is effectively root access to the host.

## Sources

1. Herlein, G. "Putting Claude in Container Jail: My localdev Setup" (Dec 2025) — https://blog.herlein.com/post/localdev-container-jail/
2. VirtusLab. "Sandcat" — https://github.com/VirtusLab/sandcat
3. akitaonrails. "ai-jail: Multi-OS sandbox for AI agents" — https://github.com/akitaonrails/ai-jail
4. OpenAI. "Codex CLI Linux Sandbox" — https://github.com/openai/codex/tree/main/codex-rs/linux-sandbox
5. containers. "Bubblewrap" — https://github.com/containers/bubblewrap
6. netblue30. "Firejail" — https://github.com/netblue30/firejail
7. Landlock documentation — https://landlock.io/
8. Northflank. "How to sandbox AI agents in 2026" — https://northflank.com/blog/how-to-sandbox-ai-agents
9. Bunnyshell. "Coding Agent Sandbox" — https://www.bunnyshell.com/guides/coding-agent-sandbox/
10. eugene1g. "agent-safehouse: Linux support using Landlock + seccomp + namespaces" — https://github.com/eugene1g/agent-safehouse/issues/14
11. Sallai, T. "Hardening with Firejail, Landlock, and bubblewrap" — https://medium.com/@tamas.sallai/hardening-with-firejail-landlock-and-bubblewrap-5d0a63155f95
12. Google Cloud. "Isolate AI code execution with Agent Sandbox (GKE + gVisor)" — https://docs.cloud.google.com/kubernetes-engine/docs/how-to/agent-sandbox
13. Alibaba. "OpenSandbox" — https://github.com/alibaba/OpenSandbox
14. kubernetes-sigs. "agent-sandbox" — https://github.com/kubernetes-sigs/agent-sandbox
