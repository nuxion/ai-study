# Hardening the Custom Bubblewrap Wrapper

Building on JAIL.md (architecture, threat model) and SANDBOX-COMPAT.md (compatibility evaluation). Each section adds a defense layer on top of the base bwrap namespace isolation from Option B.

## 1. Resource Exhaustion Protection

**Mechanism:** POSIX resource limits (`setrlimit`/`prlimit`) are inherited across `fork()` and `exec()`. Wrapping the bwrap invocation with `prlimit` applies limits to bwrap and all processes inside the sandbox. For memory limits, cgroup v2 via `systemd-run --user --scope` provides hard enforcement without root.

### How prlimit + bwrap works

`prlimit` in launch mode (no `--pid`) sets limits before execing the command. Key limits:

| Limit | Purpose | Value | Scope |
|---|---|---|---|
| `RLIMIT_NPROC` | Prevent fork bombs | 4096 | Per real UID (all processes count) |
| `RLIMIT_NOFILE` | Prevent FD exhaustion | 65536 | Per process (inherited at fork) |
| `RLIMIT_CORE` | No core dumps (may leak secrets) | 0 | Per process (inherited) |
| `MemoryMax` (cgroup) | Hard memory ceiling | 2G | Per cgroup scope (all descendants) |
| `TasksMax` (cgroup) | Stronger process limit than NPROC | 4096 | Per cgroup scope |

### Example: sandbox with resource limits

```bash
#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="${1:-.}"
PROJECT_DIR="$(realpath "$PROJECT_DIR")"
shift || true

SANDBOXED_CMD=("${@:-bash}")

BWRAP_CMD=(
  bwrap
    --ro-bind / /
    --bind "$PROJECT_DIR" "$PROJECT_DIR"
    --tmpfs /tmp
    --tmpfs /run
    --dev /dev
    --proc /proc
    --tmpfs "$HOME"
    --ro-bind "$HOME/.gitconfig" "$HOME/.gitconfig"
    --ro-bind "$HOME/.config" "$HOME/.config"
    --bind "$HOME/.claude" "$HOME/.claude"
    --unshare-pid
    --unshare-uts
    --unshare-ipc
    --die-with-parent
    --new-session
    --clearenv
    --setenv HOME "$HOME"
    --setenv PATH "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$HOME/.local/bin:$HOME/.cargo/bin"
    --setenv TERM "${TERM:-xterm}"
    --setenv HOSTNAME ai-sandbox
    -- "${SANDBOXED_CMD[@]}"
)

PRLIMIT_CMD=(
  prlimit
    --nproc=4096
    --nofile=65536
    --core=0
  -- "${BWRAP_CMD[@]}"
)

# Use systemd-run for cgroup memory limits if available
if command -v systemd-run &>/dev/null && systemctl --user is-system-running &>/dev/null 2>&1; then
  exec systemd-run --user --scope --quiet \
    -p MemoryMax=2G \
    -p MemorySwapMax=0 \
    -p TasksMax=4096 \
    -- "${PRLIMIT_CMD[@]}"
else
  exec "${PRLIMIT_CMD[@]}"
fi
```

### Prerequisites

- `prlimit` — part of `util-linux`, installed by default on all distros
- `systemd-run --user` — requires active systemd user session and cgroup v2 with memory controller delegated (default on Fedora, Arch, Ubuntu 22.04+)

**Effort: Trivial.** Adding `prlimit` is one extra line. `systemd-run` is a few more lines with a fallback.

---

## 2. Network Filtering

The challenge: the agent needs outbound connectivity (Anthropic API, npm/pip registries, GitHub) but shouldn't be able to connect to arbitrary hosts. `--unshare-net` cuts all network, which breaks the agent.

### Approach A: Landlock V4 Port Restrictions (kernel 6.5+)

**What it can do:** Restrict TCP `bind()` and `connect()` to specific **port numbers**. A process restricted to port 443 and 53 cannot connect to arbitrary ports.

**What it cannot do:** Filter by IP address or hostname. It operates at the port level only. So "only connect to api.anthropic.com:443" is not possible — it would be "connect to any host on port 443."

**Usefulness for our case:** Limited. Port-based filtering stops non-standard ports but doesn't prevent exfiltration over HTTPS (port 443) to arbitrary hosts.

```c
// Minimal Landlock V4 network rule: allow TCP connect to ports 443, 80, 53 only
struct landlock_net_port_attr net_attr = {
    .allowed_access = LANDLOCK_ACCESS_NET_CONNECT_TCP,
    .port = 443,
};
syscall(__NR_landlock_add_rule, ruleset_fd, LANDLOCK_RULE_NET_PORT, &net_attr, 0);
net_attr.port = 80;
syscall(__NR_landlock_add_rule, ruleset_fd, LANDLOCK_RULE_NET_PORT, &net_attr, 0);
net_attr.port = 53;
syscall(__NR_landlock_add_rule, ruleset_fd, LANDLOCK_RULE_NET_PORT, &net_attr, 0);
// After landlock_restrict_self(), connect() to port 8080 returns -EACCES
```

**Verdict:** Good as defense-in-depth (blocks non-standard ports), but insufficient alone for host-based allowlisting.

### Approach B: nftables + cgroup v2 Matching

**What it can do:** Kernel-enforced packet filtering scoped to a cgroup. Can filter by destination IP + port. Non-bypassable.

**Limitation:** Requires **root** for nftables rules. Works with IP addresses, not hostnames (must resolve ahead of time). CDN services with rotating IPs are hard to manage.

```bash
# Requires root for the nftables part
# 1. Run sandbox in a named cgroup
systemd-run --user --scope --unit=ai-sandbox -- bwrap ...

# 2. nftables rules (requires root)
sudo nft add table inet sandbox_filter
sudo nft add chain inet sandbox_filter output '{ type filter hook output priority 0; policy accept; }'
sudo nft add rule inet sandbox_filter output \
  socket cgroupv2 level 5 "ai-sandbox.scope" \
  ip daddr != '{ 104.18.32.7, 140.82.121.4 }' \
  tcp dport '{ 80, 443 }' drop
```

**Verdict:** Strong enforcement, but requires root and IP-based rules. Not practical for a single-developer rootless setup.

### Approach C: slirp4netns + Proxy (Recommended for Non-Bypassable Filtering)

**What it can do:** Create an isolated network namespace via `--unshare-net`, then provide filtered connectivity through a user-space network stack (`slirp4netns`) routed through a host-side forward proxy with an allowlist.

**Why this is non-bypassable:** The sandbox has no network interface except what slirp4netns provides. Direct connections to arbitrary IPs are impossible — all traffic goes through the gateway (10.0.2.2) where the proxy runs.

```bash
#!/usr/bin/env bash
set -euo pipefail
# sandbox-with-proxy.sh — bwrap + slirp4netns + tinyproxy

PROJECT_DIR="${1:-.}"
PROJECT_DIR="$(realpath "$PROJECT_DIR")"
shift || true

PROXY_PORT=8118

# 1. Start tinyproxy with allowlist on host
TINYPROXY_CONF=$(mktemp)
cat > "$TINYPROXY_CONF" <<EOF
Port $PROXY_PORT
Listen 0.0.0.0
Timeout 600
FilterDefaultDeny Yes
Filter "$TINYPROXY_CONF.filter"
FilterURLs Off
FilterExtended Off
MaxClients 20
LogLevel Error
EOF

cat > "$TINYPROXY_CONF.filter" <<EOF
api\.anthropic\.com
github\.com
objects\.githubusercontent\.com
registry\.npmjs\.org
pypi\.org
files\.pythonhosted\.org
EOF

tinyproxy -c "$TINYPROXY_CONF" &
PROXY_PID=$!
trap "kill $PROXY_PID 2>/dev/null; rm -f '$TINYPROXY_CONF' '$TINYPROXY_CONF.filter'" EXIT

# 2. Launch bwrap with --unshare-net (no network)
bwrap \
  --ro-bind / / \
  --bind "$PROJECT_DIR" "$PROJECT_DIR" \
  --tmpfs /tmp \
  --dev /dev \
  --proc /proc \
  --tmpfs "$HOME" \
  --ro-bind "$HOME/.gitconfig" "$HOME/.gitconfig" \
  --ro-bind "$HOME/.config" "$HOME/.config" \
  --bind "$HOME/.claude" "$HOME/.claude" \
  --unshare-pid --unshare-uts --unshare-ipc \
  --unshare-net \
  --die-with-parent \
  --new-session \
  --clearenv \
  --setenv HOME "$HOME" \
  --setenv PATH "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$HOME/.local/bin" \
  --setenv TERM "${TERM:-xterm}" \
  --setenv HOSTNAME ai-sandbox \
  -- sleep infinity &
BWRAP_PID=$!

# 3. Attach slirp4netns to provide filtered network
sleep 0.5  # wait for namespace setup
slirp4netns --configure --mtu=65520 --disable-host-loopback "$BWRAP_PID" tap0 &
SLIRP_PID=$!
sleep 0.5  # wait for network

# 4. Enter the sandbox with proxy env vars
# slirp4netns gateway is 10.0.2.2
nsenter -t "$BWRAP_PID" -a -- env \
  http_proxy="http://10.0.2.2:$PROXY_PORT" \
  https_proxy="http://10.0.2.2:$PROXY_PORT" \
  "${@:-bash}"

# Cleanup
kill "$BWRAP_PID" "$SLIRP_PID" 2>/dev/null
```

**Caveats:**
- PID coordination between bwrap, slirp4netns, and nsenter is the main complexity
- slirp4netns must be installed (`apt install slirp4netns` / `pacman -S slirp4netns`)
- tinyproxy must be installed (`apt install tinyproxy` / `pacman -S tinyproxy`)
- The proxy only filters HTTP/HTTPS — non-HTTP traffic (DNS, raw TCP) goes through slirp4netns unfiltered. DNS is handled by slirp4netns's built-in resolver (10.0.2.3)
- Programs that bypass `http_proxy` env vars (e.g., direct socket connections) can still reach the internet via slirp4netns. To prevent this, block all traffic on the host except to the proxy port — this requires host-side iptables (root)

**Verdict:** Most robust rootless approach. Non-bypassable at the namespace level. The proxy env var bypass risk is real but lower than Approach A (shared-net proxy) because the only route out is through slirp4netns.

### Comparison

| Approach | Host Allowlist | Needs Root | Bypassable | Effort |
|---|---|---|---|---|
| Landlock V4 (port-only) | No (port only) | No | No (kernel-enforced) | Moderate (C/Rust helper) |
| nftables + cgroup | Yes (IP-based) | Yes | No (kernel-enforced) | Moderate |
| slirp4netns + tinyproxy | Yes (hostname) | No | Partially (env var bypass) | Significant |
| slirp4netns + tinyproxy + host iptables | Yes (hostname) | Yes (for iptables) | No | Significant |

---

## 3. Sandbox Escape Hardening

### Does bwrap's `--proc /proc` prevent the `/proc/self/root` escape?

**Yes, when the mount namespace is properly configured.** `/proc/self/root` is a symlink that resolves to the root of the calling process's mount namespace. In a bwrap sandbox with a new mount namespace, `/proc/self/root` points to the **sandbox root**, not the host root.

The escape only works when:
1. **No mount namespace isolation** — if bwrap doesn't create a new mount namespace, `/proc/self/root` points to the real host root
2. **Leaked file descriptors** — `/proc/self/fd/N` pointing to host files can bypass mount namespace isolation
3. **Shared PID namespace** — `/proc/<host_pid>/root` for host PIDs would expose the host root. With `--unshare-pid`, host PIDs are invisible
4. **Overly permissive bind mounts** — if `--ro-bind / /` is used (our script does this), the host filesystem is visible read-only. `/proc/self/root` just shows the sandbox root, which is the read-only host filesystem. This is not an escape per se — the mount namespace already exposes this. The real protection is the read-only nature + Landlock

**Bottom line:** With our bwrap script using `--ro-bind / /` + `--unshare-pid` + `--proc /proc`, `/proc/self/root` shows the sandbox root (read-only `/`), not an escape path to writable host directories. The Ona incident was specific to a sandbox that had writable bind-mounts and allowed the agent to access paths outside the intended workspace via `/proc/self/root/usr/bin/npx`.

### What Landlock adds on top

Landlock provides VFS-level restrictions that are orthogonal to namespaces:

- Even if `/proc/self/root` resolves to `/`, Landlock can restrict which paths under `/` are readable/writable/executable
- Closes symlink traversal tricks within allowed bind-mounts
- Survives `fork()`/`exec()` — child processes inherit restrictions
- Works inside bwrap namespaces (stackable, fully compatible)

### Minimal Landlock helper (Python with ctypes)

This helper applies Landlock restrictions, then execs the sandbox command. It would be invoked before bwrap, or inside bwrap as a wrapper.

```python
#!/usr/bin/env python3
"""landlock_helper.py — Apply Landlock filesystem restrictions, then exec."""
import ctypes
import ctypes.util
import os
import struct
import sys

libc = ctypes.CDLL(ctypes.util.find_library("c"), use_errno=True)

# Syscall numbers (x86_64)
NR_LANDLOCK_CREATE_RULESET = 444
NR_LANDLOCK_ADD_RULE = 445
NR_LANDLOCK_RESTRICT_SELF = 446
PR_SET_NO_NEW_PRIVS = 38

# Access flags (ABI V1 minimum)
ACCESS_FS_EXECUTE       = 1 << 0
ACCESS_FS_WRITE_FILE    = 1 << 1
ACCESS_FS_READ_FILE     = 1 << 2
ACCESS_FS_READ_DIR      = 1 << 3
ACCESS_FS_REMOVE_DIR    = 1 << 4
ACCESS_FS_REMOVE_FILE   = 1 << 5
ACCESS_FS_MAKE_CHAR     = 1 << 6
ACCESS_FS_MAKE_DIR      = 1 << 7
ACCESS_FS_MAKE_REG      = 1 << 8
ACCESS_FS_MAKE_SOCK     = 1 << 9
ACCESS_FS_MAKE_FIFO     = 1 << 10
ACCESS_FS_MAKE_BLOCK    = 1 << 11
ACCESS_FS_MAKE_SYM      = 1 << 12

ALL_FS = (ACCESS_FS_EXECUTE | ACCESS_FS_WRITE_FILE | ACCESS_FS_READ_FILE |
          ACCESS_FS_READ_DIR | ACCESS_FS_REMOVE_DIR | ACCESS_FS_REMOVE_FILE |
          ACCESS_FS_MAKE_CHAR | ACCESS_FS_MAKE_DIR | ACCESS_FS_MAKE_REG |
          ACCESS_FS_MAKE_SOCK | ACCESS_FS_MAKE_FIFO | ACCESS_FS_MAKE_BLOCK |
          ACCESS_FS_MAKE_SYM)
READ_ONLY = ACCESS_FS_EXECUTE | ACCESS_FS_READ_FILE | ACCESS_FS_READ_DIR

RULE_PATH_BENEATH = 1
O_PATH = 0o10000000

def syscall(nr, *args):
    r = libc.syscall(ctypes.c_long(nr), *[ctypes.c_long(a) for a in args])
    if r < 0:
        errno = ctypes.get_errno()
        raise OSError(errno, os.strerror(errno))
    return r

def apply_landlock(writable_paths, readable_paths):
    # Create ruleset
    # struct landlock_ruleset_attr { u64 handled_access_fs; }
    attr = struct.pack("Q", ALL_FS)
    buf = ctypes.create_string_buffer(attr)
    ruleset_fd = syscall(NR_LANDLOCK_CREATE_RULESET,
                         ctypes.addressof(buf), len(attr), 0)

    def add_path_rule(path, access):
        fd = os.open(path, O_PATH | os.O_CLOEXEC)
        try:
            # struct landlock_path_beneath_attr { u64 allowed_access; s32 parent_fd; }
            rule = struct.pack("Qi", access, fd)  # Q=u64, i=s32 + padding
            rule_buf = ctypes.create_string_buffer(rule)
            syscall(NR_LANDLOCK_ADD_RULE, ruleset_fd,
                    RULE_PATH_BENEATH, ctypes.addressof(rule_buf), 0)
        finally:
            os.close(fd)

    # Add writable paths
    for p in writable_paths:
        if os.path.exists(p):
            add_path_rule(p, ALL_FS)

    # Add readable paths
    for p in readable_paths:
        if os.path.exists(p):
            add_path_rule(p, READ_ONLY)

    # Enforce
    libc.prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0)
    syscall(NR_LANDLOCK_RESTRICT_SELF, ruleset_fd, 0)
    os.close(ruleset_fd)

if __name__ == "__main__":
    project_dir = os.environ.get("PROJECT_DIR", os.getcwd())
    home = os.environ["HOME"]

    apply_landlock(
        writable_paths=[
            project_dir,
            "/tmp",
            "/run",
            os.path.join(home, ".claude"),
        ],
        readable_paths=[
            "/usr",
            "/etc",
            "/opt",
            "/dev",
            "/proc",
            home,  # read-only home (tmpfs in bwrap)
        ],
    )
    # Exec the command
    os.execvp(sys.argv[1], sys.argv[1:])
```

Usage inside the bwrap sandbox:

```bash
bwrap ... -- python3 /path/to/landlock_helper.py claude --dangerously-skip-permissions
```

### Other known bwrap escape vectors

| Vector | Risk | Mitigation |
|---|---|---|
| **Symlink races (TOCTOU)** | Mount source swapped during setup via symlink race in `/tmp` | Use `--tmpfs /tmp` (don't bind host /tmp) |
| **Mount propagation** | Host mounts propagate into sandbox if not set to private | `--unshare-all` (bwrap defaults to MS_PRIVATE) |
| **`/sys` abuse** | `/sys/firmware/efi/efivars` writable = can brick UEFI; `/sys/fs/cgroup` can escape cgroup | Mount `/sys` read-only or not at all; bind only needed paths |
| **Leaked file descriptors** | Host FDs inherited into sandbox via `/proc/self/fd/N` | bwrap closes FDs by default; use `--new-session` |
| **TIOCSTI terminal injection** | Sandboxed process injects keystrokes into parent terminal | `--new-session` (creates new session); kernel 6.2+ restricts TIOCSTI |
| **Abstract Unix sockets** | Shared network namespace exposes D-Bus, X11 sockets | `--unshare-net` or `--unshare-all` |
| **ptrace** | Attach to host processes, access their `/proc/<pid>/root` | `--new-session` + seccomp blocking `ptrace` |
| **setuid binaries** | Privilege escalation inside sandbox | `PR_SET_NO_NEW_PRIVS` (set by `--new-session` or Landlock) |

### What breaks if we block `/proc/self/root`?

Masking `/proc/self/root` (e.g., bind-mount `/dev/null` on it) is **safe for typical dev tools**:

| Tool | Uses `/proc/self/root`? | Impact |
|---|---|---|
| Node.js | No (uses `/proc/self/exe` for `process.execPath`) | None |
| Python | No (uses `/proc/self/exe` for `sys.executable`) | None |
| git | No | None |
| curl/wget | No | None |
| Compilers (gcc, rustc) | No | None |
| bash/fish/zsh | No | None |
| Debuggers (gdb) | Maybe (resolves target process paths) | Minor — edge case |

**Important:** Do NOT mask `/proc/self/exe` — Node.js and Python depend on it. Only `/proc/self/root` is safe to mask.

**However**, in our bwrap setup with `--ro-bind / /` and `--unshare-pid`, masking `/proc/self/root` is unnecessary: it already points to the sandbox root (the read-only `/`). The real protection comes from the mount namespace + read-only mounts + Landlock.

### What tools are affected by seccomp?

A restrictive seccomp-bpf filter (like ai-jail's, blocking ~30 dangerous syscalls) does **not** break most development tools. Only three categories are affected.

#### Critical distinction: clone() for spawning vs. namespaces

The seccomp filter does NOT block `clone()` entirely — that would break all software. It blocks `clone()` with **namespace flags** (`CLONE_NEWUSER`, `CLONE_NEWPID`, `CLONE_NEWNET`, etc.) via argument inspection. Standard process spawning (`fork()`/`exec()`, threads via `CLONE_THREAD`) is always allowed.

**The `clone3` footgun:** If the filter returns `EPERM` for `clone3()` instead of `ENOSYS`, modern glibc (2.34+) will NOT fall back to `clone()` and basic process spawning breaks across the board. The filter **must** return `ENOSYS` for `clone3()` to trigger the fallback path.

#### Compatibility table

| Tool | Works? | Blocked Syscalls | Workaround |
|---|---|---|---|
| **Headless Chromium / Playwright** | Partial | `clone(NS flags)`, `unshare`, `seccomp` | `--no-sandbox` / `PLAYWRIGHT_CHROMIUM_SANDBOX=0` |
| **Docker / Podman CLI** | **NO** | `mount`, `pivot_root`, `unshare`, `setns`, `clone(NS)` | External daemon via socket only |
| **strace / gdb / debuggers** | **NO** | `ptrace` | Debug outside sandbox |
| git | YES | — | — |
| Node.js | YES | — | Ensure `clone3` returns `ENOSYS` |
| Python | YES | — | — |
| gcc / rustc / go build | YES | — | — |
| curl / wget | YES | — | — |
| bash / fish / zsh | YES | — | — |
| cargo / npm / pip | YES | — | — |
| make / cmake / ninja | YES | — | — |

#### Details on the three affected categories

**Chromium** — has its own two-layer sandbox: Layer 1 uses `clone(CLONE_NEWUSER, CLONE_NEWPID)` for namespace isolation, Layer 2 installs its own seccomp filter. The outer seccomp filter blocks the namespace creation calls, so Layer 1 fails. Workaround: `--no-sandbox` flag disables Chromium's internal sandbox. This is safe when already inside an outer sandbox (bwrap provides the isolation instead). Nested seccomp filters (Layer 2) actually work fine — seccomp is stackable with AND semantics.

**Container runtimes** — Docker/Podman need `mount()`, `pivot_root()`, `unshare()`, `setns()`, and `clone()` with namespace flags. These are exactly the syscalls a sandbox blocks. Running containers inside a sandbox is essentially sandbox escape. The only option is talking to an external Docker daemon via the socket (but mounting the Docker socket is itself a security risk — see JAIL.md).

**Debuggers** — `ptrace` is intentionally blocked because it enables sandbox escape (a ptrace'd process can modify syscall arguments to bypass seccomp). `strace` is 100% ptrace. `gdb`/`lldb` need it for breakpoints, single-stepping, memory inspection. `perf` uses `perf_event_open` (also commonly blocked). Use printf-debugging or log-based debugging inside the sandbox, or debug outside it.

#### Everything else works

Standard dev tools — compilers, interpreters, shells, build tools, package managers, network tools, VCS — use only standard POSIX syscalls (`fork`, `exec`, `read`, `write`, `mmap`, `socket`, `connect`, etc.) and are completely unaffected.

---

## 4. Lightweight Network Proxy

### Recommended: tinyproxy with allowlist

The simplest option for hostname-based egress filtering without TLS interception. tinyproxy is a ~70KB binary available in all distro repos, supports regex-based host allowlists with a 5-line config.

**How it works:** tinyproxy acts as an HTTP/HTTPS forward proxy. For HTTPS, it handles CONNECT tunnels — it sees the target hostname in plaintext (from the CONNECT request) and can allow/deny it **without performing TLS interception**. No CA certificate installation needed inside the sandbox.

### Setup

```bash
# Install
sudo apt install tinyproxy   # Debian/Ubuntu
sudo pacman -S tinyproxy     # Arch

# Or on any distro (tiny C program):
# wget + compile from https://github.com/tinyproxy/tinyproxy
```

### Allowlist config

```bash
# /tmp/sandbox-proxy.conf
Port 8118
Listen 127.0.0.1
Timeout 600
MaxClients 20
LogLevel Error

# Default deny — only allowlisted hosts pass
FilterDefaultDeny Yes
Filter "/tmp/sandbox-proxy.filter"
FilterURLs Off
FilterExtended On
```

```bash
# /tmp/sandbox-proxy.filter (one regex per line)
^api\.anthropic\.com$
^sentry\.io$
^github\.com$
^(.*\.)?githubusercontent\.com$
^registry\.npmjs\.org$
^pypi\.org$
^files\.pythonhosted\.org$
```

### Integration with bwrap

**Simple version (shared network, bypassable):**

```bash
#!/usr/bin/env bash
set -euo pipefail
# sandbox-proxy.sh — bwrap + tinyproxy (advisory filtering)

PROJECT_DIR="${1:-.}"
PROJECT_DIR="$(realpath "$PROJECT_DIR")"
shift || true

# Write proxy config
CONF=$(mktemp /tmp/sandbox-proxy-XXXX.conf)
FILTER=$(mktemp /tmp/sandbox-proxy-XXXX.filter)
trap "kill \$PROXY_PID 2>/dev/null; rm -f '$CONF' '$FILTER'" EXIT

cat > "$FILTER" <<'EOF'
^api\.anthropic\.com$
^sentry\.io$
^(.*\.)?github\.com$
^(.*\.)?githubusercontent\.com$
^registry\.npmjs\.org$
^pypi\.org$
^files\.pythonhosted\.org$
EOF

cat > "$CONF" <<EOF
Port 8118
Listen 127.0.0.1
Timeout 600
MaxClients 20
LogLevel Error
FilterDefaultDeny Yes
Filter "$FILTER"
FilterURLs Off
FilterExtended On
EOF

tinyproxy -c "$CONF" &
PROXY_PID=$!
sleep 0.3

exec prlimit --nproc=4096 --nofile=65536 --core=0 -- \
  bwrap \
    --ro-bind / / \
    --bind "$PROJECT_DIR" "$PROJECT_DIR" \
    --tmpfs /tmp \
    --tmpfs /run \
    --dev /dev \
    --proc /proc \
    --tmpfs "$HOME" \
    --ro-bind "$HOME/.gitconfig" "$HOME/.gitconfig" \
    --ro-bind "$HOME/.config" "$HOME/.config" \
    --bind "$HOME/.claude" "$HOME/.claude" \
    --unshare-pid --unshare-uts --unshare-ipc \
    --die-with-parent \
    --new-session \
    --clearenv \
    --setenv HOME "$HOME" \
    --setenv PATH "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$HOME/.local/bin:$HOME/.cargo/bin" \
    --setenv TERM "${TERM:-xterm}" \
    --setenv HOSTNAME ai-sandbox \
    --setenv http_proxy "http://127.0.0.1:8118" \
    --setenv https_proxy "http://127.0.0.1:8118" \
    --setenv HTTP_PROXY "http://127.0.0.1:8118" \
    --setenv HTTPS_PROXY "http://127.0.0.1:8118" \
    --setenv ANTHROPIC_API_KEY "${ANTHROPIC_API_KEY:-}" \
    -- "${@:-bash}"
```

```bash
# Usage
chmod +x sandbox-proxy.sh
./sandbox-proxy.sh /home/nuxion/Projects/ai-study claude --dangerously-skip-permissions
```

**Bypass risk:** The proxy is advisory — programs that ignore `http_proxy` can connect directly. Most common dev tools (curl, pip, npm, Node.js http module, Python requests) respect proxy env vars. Claude Code and most AI agents use standard HTTP libraries that respect these vars. But it's not a hard boundary.

### Alternatives considered

| Option | Pros | Cons |
|---|---|---|
| **tinyproxy** (recommended) | 5-line config, hostname allowlists, no TLS interception needed, ~70KB binary | Advisory (bypassable with direct sockets), no credential substitution |
| **mitmproxy regular mode** | Python scripting, can inspect request content, credential substitution possible | Heavier (~50MB), TLS interception requires CA trust for content inspection |
| **slirp4netns + tinyproxy** | Non-bypassable (isolated network namespace) | Significant setup complexity, PID coordination between bwrap and slirp4netns |
| **Custom Go/Rust proxy** | Minimal dependencies, can embed allowlist | Must write and maintain code |

### When to upgrade from tinyproxy to mitmproxy

Add mitmproxy if you need:
- Credential substitution (inject real API keys at proxy level, sandbox only sees placeholders)
- Request content inspection (log what data the agent sends)
- Response modification (inject security headers, block specific response patterns)

```bash
# mitmproxy equivalent (run on host):
mitmproxy --mode regular --listen-port 8118 -s allowlist_addon.py

# allowlist_addon.py:
# from mitmproxy import http
# ALLOWED = {"api.anthropic.com", "github.com", "registry.npmjs.org", "pypi.org"}
# def request(flow: http.HTTPFlow):
#     if flow.request.pretty_host not in ALLOWED:
#         flow.kill()
```

---

## Summary

| Layer | Mechanism | Threats Covered | Needs Root | Effort | Status |
|---|---|---|---|---|---|
| **Namespaces** (base) | bwrap `--unshare-*` | Filesystem, process isolation, IPC | No | Already done | Baseline |
| **Env control** | bwrap `--clearenv` + `--setenv` | Credential exfiltration (env vars) | No | Trivial | Baseline |
| **Resource limits** | `prlimit` + `systemd-run --user` | Fork bombs, FD exhaustion, OOM, core dumps | No | Trivial | Add now |
| **Landlock** | Python/C helper + `landlock_restrict_self()` | Sandbox escape (/proc tricks, symlinks), fine-grained FS | No | Moderate | Add next |
| **Proxy (advisory)** | tinyproxy with allowlist | Network data leak (most tools respect proxy) | No | Trivial | Add now |
| **Proxy (enforced)** | slirp4netns + `--unshare-net` + tinyproxy | Network data leak (all traffic) | No | Significant | Future |
| **seccomp** | BPF filter blocking dangerous syscalls | ptrace, module loading, namespace escape | No | Moderate | Future (breaks: Chromium needs `--no-sandbox`, debuggers blocked, Docker incompatible; everything else works) |

### Recommended incremental order

1. **Now:** Add `prlimit` + `systemd-run` (trivial, covers resource exhaustion)
2. **Now:** Add tinyproxy with allowlist (trivial, covers most network exfiltration)
3. **Next:** Add Landlock helper (moderate, closes escape vectors)
4. **Later:** Add slirp4netns for enforced network filtering (significant, for high-security needs)
5. **Later:** Add seccomp filter (moderate, blocks dangerous syscalls but may conflict with some tools)

## Sources

- prlimit(1) manpage — https://man7.org/linux/man-pages/man1/prlimit.1.html
- systemd-run(1) — https://www.freedesktop.org/software/systemd/man/systemd-run.html
- Landlock documentation — https://landlock.io/
- Landlock kernel docs — https://docs.kernel.org/userspace-api/landlock.html
- tinyproxy — https://tinyproxy.github.io/
- slirp4netns — https://github.com/rootless-containers/slirp4netns
- bwrap(1) manpage — https://manpages.debian.org/testing/bubblewrap/bwrap.1.en.html
- nftables cgroup matching — https://wiki.nftables.org/wiki-nftables/index.php/Matching_packet_metainformation
