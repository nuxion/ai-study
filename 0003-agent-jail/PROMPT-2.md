You are a Security Engineer. Continue the analysis from JAIL.md (architecture, threat model) and SANDBOX-COMPAT.md (compatibility evaluation).

## Decision

We are moving forward with **Option B: Custom bubblewrap wrapper script**. The goal is to harden it incrementally, adding the defense layers described in JAIL.md Section 3 on top of the base bwrap namespace isolation.

## Tasks

For each task below, explain the mechanism, show a working bash example that extends the bwrap wrapper script from SANDBOX-COMPAT.md, and rate the effort (trivial / moderate / significant).

### 1. Resource Exhaustion Protection

Add resource limits (Layer 4 from JAIL.md) to the bwrap wrapper. Cover:
- `RLIMIT_NPROC` (fork bomb prevention)
- `RLIMIT_NOFILE` (file descriptor exhaustion)
- `RLIMIT_AS` or cgroup v2 memory limits
- `RLIMIT_CORE=0` (prevent core dumps leaking secrets)

Show how to apply these using `prlimit` or a small helper that wraps the bwrap invocation.

### 2. Network Filtering

Evaluate approaches to restrict outbound network access **without** full `--unshare-net` (which breaks the agent's API connectivity). Consider:
- Landlock V4 network rules (kernel 6.5+): restrict TCP bind/connect to specific ports
- nftables/iptables with cgroup matching: filter traffic from the sandbox process group
- slirp4netns or a user-space network stack: create a filtered network namespace

For each approach, show whether it can implement an allowlist (e.g., only allow connections to `api.anthropic.com:443` and `github.com:443`).

### 3. Sandbox Escape Hardening

JAIL.md Section 2 documents the `/proc/self/root` escape vector (real incident at Ona). Evaluate:
- Does bwrap's `--proc /proc` mount prevent this? Under what conditions?
- What does Landlock add on top? Show a minimal Landlock example (C or Python with ctypes) that restricts filesystem access after fork, before exec.
- Are there other known escape vectors for bwrap sandboxes? (symlink races, mount propagation, `/sys` abuse)
- What agent functionality breaks if we block `/proc/self/root` and similar escape paths? (e.g., does masking `/proc` entries affect process management, debugging, or tool compatibility?)
- What tools can be affected by **seccomp** ?  

### 4. Lightweight Network Proxy

Find the simplest way to add a transparent network proxy for egress filtering and optional credential substitution, without the full Sandcat stack (Docker + WireGuard + mitmproxy). Consider:
- mitmproxy in regular mode (no WireGuard) with `http_proxy`/`https_proxy` env vars
- A lightweight Go/Rust proxy that only does allowlist filtering (no TLS interception)
- Using `slirp4netns` + `--unshare-net` to route traffic through a user-space network stack with filtering

Show a working example of the recommended approach.

## Output

Write everything to `BWRAP-HARDENING.md` with a section per task, bash/code examples, and a final summary table rating each hardening layer by effort and threat coverage.
