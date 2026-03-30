# Agent Jail — Implementation

## 1. The `agent-jail.sh` Script

```bash
#!/usr/bin/env bash
# agent-jail.sh v0.2.0 — Sandbox wrapper for AI coding agents using bubblewrap
# Layers: namespace isolation, env control, resource limits, seccomp,
#         optional proxy, optional browser support
set -euo pipefail

# ─── Defaults ────────────────────────────────────────────────────────────────

VERSION="0.2.0"
DEFAULT_CMD=(bash)
PROXY_PORT=8118
MEMORY_LIMIT="2G"
NPROC_LIMIT=4096
NOFILE_LIMIT=65536

# Env vars that are NEVER forwarded, even if explicitly requested
ENV_BLOCKLIST=(
  AWS_SECRET_ACCESS_KEY
  AWS_SESSION_TOKEN
  SSH_AUTH_SOCK
  GPG_AGENT_INFO
  GIT_ASKPASS
)

# Default proxy allowlist (one regex per line, for tinyproxy FilterExtended)
DEFAULT_ALLOWLIST=(
  '^api\.anthropic\.com$'
  '^sentry\.io$'
  '^(.*\.)?github\.com$'
  '^(.*\.)?githubusercontent\.com$'
  '^registry\.npmjs\.org$'
  '^pypi\.org$'
  '^files\.pythonhosted\.org$'
)

# Dirs that are NEVER mounted writable
SENSITIVE_DIRS=(.ssh .gnupg .aws .mozilla .password-store)

# AI tool dirs mounted read-write inside $HOME tmpfs
AI_TOOL_DIRS=(.claude .codex .aider .opencode)

# Dotfiles/dirs mounted read-only inside $HOME tmpfs
RO_HOME_ENTRIES=(.gitconfig .config .local .cargo/registry .claude.json)

# ─── CLI Parsing ─────────────────────────────────────────────────────────────

BROWSER=false
LOCKDOWN=false
NET_LIMIT=false
NO_SECCOMP=false
DRY_RUN=false
EXTRA_HOSTS=()
EXTRA_ENVS=()
PROJECT_DIR=""
USER_CMD=()

usage() {
  cat <<EOF
agent-jail.sh v${VERSION} — Sandbox AI coding agents with bubblewrap

USAGE:
  agent-jail.sh [OPTIONS] [<project-dir>] [-- <command> [args...]]

OPTIONS:
  --browser           Mount /dev/shm, Playwright cache, set PLAYWRIGHT_CHROMIUM_SANDBOX=0
  --lockdown          Read-only project dir, no network (--unshare-net)
  --net-limit         Start tinyproxy with hostname allowlist (advisory egress filtering)
  --allow-host PAT    Add regex pattern to proxy allowlist (repeatable, implies --net-limit)
  --env VAR           Forward env var into sandbox (repeatable). Blocked: ${ENV_BLOCKLIST[*]}
  --no-seccomp        Disable seccomp filter (needed for strace/gdb debugging)
  --dry-run           Print the bwrap command without executing
  --help              Show this help

DEFAULTS:
  Command:            bash
  Resource limits:    NPROC=${NPROC_LIMIT}, NOFILE=${NOFILE_LIMIT}, CORE=0, MEM=${MEMORY_LIMIT}
  Home:               tmpfs with selective dotfile layering
  Env:                cleared; only HOME, PATH, TERM, HOSTNAME set
  Seccomp:            enabled (blocks ptrace, mount, unshare, bpf, and ~25 other dangerous syscalls)

SECCOMP COMPATIBILITY:
  Breaks:  strace/gdb (ptrace blocked), Docker/Podman (mount/unshare blocked)
  Works:   git, python, node, compilers, shells, cargo/npm/pip, curl, make
  Note:    Chromium needs --browser flag (sets PLAYWRIGHT_CHROMIUM_SANDBOX=0)

EXAMPLES:
  agent-jail.sh ~/Projects/myapp -- claude --dangerously-skip-permissions
  agent-jail.sh --env ANTHROPIC_API_KEY --net-limit ~/Projects/myapp
  agent-jail.sh --browser ~/Projects/myapp -- browser-tool launch https://example.com -s h1
  agent-jail.sh --lockdown ~/Projects/myapp
  agent-jail.sh --no-seccomp ~/Projects/myapp -- strace ls
  agent-jail.sh --dry-run ~/Projects/myapp
EOF
  exit 0
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --browser)     BROWSER=true; shift ;;
    --lockdown)    LOCKDOWN=true; shift ;;
    --net-limit)   NET_LIMIT=true; shift ;;
    --allow-host)  EXTRA_HOSTS+=("$2"); NET_LIMIT=true; shift 2 ;;
    --env)         EXTRA_ENVS+=("$2"); shift 2 ;;
    --no-seccomp)  NO_SECCOMP=true; shift ;;
    --dry-run)     DRY_RUN=true; shift ;;
    --help|-h)     usage ;;
    --)            shift; USER_CMD=("$@"); break ;;
    -*)            echo "Unknown option: $1" >&2; exit 1 ;;
    *)
      if [[ -z "$PROJECT_DIR" ]]; then
        PROJECT_DIR="$1"; shift
      else
        echo "Unexpected argument: $1 (project dir already set to $PROJECT_DIR)" >&2; exit 1
      fi
      ;;
  esac
done

if [[ -z "$PROJECT_DIR" ]]; then
  PROJECT_DIR="$(pwd)"
fi

PROJECT_DIR="$(realpath "$PROJECT_DIR")"
if [[ ! -d "$PROJECT_DIR" ]]; then
  echo "Error: $PROJECT_DIR is not a directory" >&2
  exit 1
fi

if [[ ${#USER_CMD[@]} -eq 0 ]]; then
  USER_CMD=("${DEFAULT_CMD[@]}")
fi

# ─── Detect toolchain directories ───────────────────────────────────────────
# Bind-mount well-known toolchain dirs (read-only) and extend PATH so that
# tools like claude/node/python are available both as direct commands and
# inside interactive bash sessions.

TOOLCHAIN_BINDS=()
TOOLCHAIN_PATH=""

KNOWN_TOOLCHAINS=(
  ".nvm:versions/node/*/bin"
  ".volta:bin"
  ".fnm:node-versions/*/installation/bin"
  ".local/share/mise:installs/*/latest/bin"
  ".deno:bin"
)

for entry in "${KNOWN_TOOLCHAINS[@]}"; do
  tc_dir="${entry%%:*}"
  bin_pattern="${entry#*:}"
  tc_full="$HOME/$tc_dir"

  [[ -d "$tc_full" ]] || continue
  TOOLCHAIN_BINDS+=(--ro-bind "$tc_full" "$tc_full")

  for bin_dir in $tc_full/$bin_pattern; do
    [[ -d "$bin_dir" ]] && TOOLCHAIN_PATH="$bin_dir:$TOOLCHAIN_PATH"
  done
done

# --new-session calls setsid() which detaches the controlling terminal.
# Without a PTY, bash prints "cannot set terminal process group" and disables
# job control. Wrap the command with `script` to allocate a PTY inside the
# sandbox, preserving both --new-session security and interactive shell UX.
if [[ -t 0 ]]; then
  USER_CMD=(script -qc "$(printf '%q ' "${USER_CMD[@]}")" /dev/null)
fi

# ─── Dependency Checks ───────────────────────────────────────────────────────

check_dep() {
  if ! command -v "$1" &>/dev/null; then
    echo "Error: '$1' is required but not found. Install: $2" >&2
    exit 1
  fi
}

check_dep bwrap "sudo apt install bubblewrap  OR  sudo pacman -S bubblewrap"
check_dep prlimit "part of util-linux (should be pre-installed)"

if $NET_LIMIT; then
  check_dep tinyproxy "sudo apt install tinyproxy  OR  sudo pacman -S tinyproxy"
fi

# ─── Seccomp Filter Generation (Layer 6) ────────────────────────────────────

SECCOMP_BPF=""

generate_seccomp_filter() {
  # Generate a BPF binary that blocks dangerous syscalls.
  # Written to a temp file, passed to bwrap via --seccomp FD.
  # Architecture: x86_64 only. Default-allow policy.
  SECCOMP_BPF=$(mktemp /tmp/agent-jail-seccomp-XXXX.bpf)
  python3 -c '
import struct, sys

# BPF instruction packing: struct sock_filter { u16 code; u8 jt, jf; u32 k; }
def stmt(code, k):
    return struct.pack("HBBI", code, 0, 0, k)
def jump(code, k, jt, jf):
    return struct.pack("HBBI", code, jt, jf, k)

# BPF constants
BPF_LD, BPF_JMP, BPF_RET = 0x00, 0x05, 0x06
BPF_W, BPF_ABS, BPF_K, BPF_JEQ = 0x00, 0x20, 0x00, 0x10
SECCOMP_RET_ALLOW = 0x7FFF0000
SECCOMP_RET_KILL  = 0x00000000
SECCOMP_RET_ERRNO = 0x00050000
ENOSYS = 38
AUDIT_ARCH_X86_64 = 0xC000003E

# x86_64 syscall numbers to block (return KILL)
blocked = [
    101,  # ptrace
    165,  # mount
    166,  # umount2
    155,  # pivot_root
    163,  # acct
    164,  # settimeofday
    167,  # swapon
    168,  # swapoff
    169,  # reboot
    175,  # init_module
    176,  # delete_module
    179,  # quotactl
    227,  # clock_settime
    246,  # kexec_load
    248,  # add_key
    249,  # request_key
    250,  # keyctl
    272,  # unshare
    298,  # perf_event_open
    308,  # setns
    312,  # kcmp
    313,  # finit_module
    320,  # kexec_file_load
    321,  # bpf
    323,  # userfaultfd
    425,  # io_uring_setup
    426,  # io_uring_enter
    427,  # io_uring_register
]
CLONE3_NR = 435  # returns ENOSYS so glibc falls back to clone()

prog = bytearray()

# 1. Load architecture
prog += stmt(BPF_LD | BPF_W | BPF_ABS, 4)

# 2. Check arch == x86_64; if not, jump to KILL at end
# Total instructions after this: 1(load nr) + len(blocked)(checks) + 1(clone3) + 3(returns) = len(blocked)+5
jf_to_kill = len(blocked) + 4
prog += jump(BPF_JMP | BPF_JEQ | BPF_K, AUDIT_ARCH_X86_64, 0, jf_to_kill)

# 3. Load syscall number
prog += stmt(BPF_LD | BPF_W | BPF_ABS, 0)

# 4. Check each blocked syscall -> jump to KILL
for i, nr in enumerate(sorted(blocked)):
    remaining = (len(blocked) - i - 1) + 1  # remaining checks + clone3 check
    jt = remaining + 2  # skip remaining + ALLOW + ENOSYS -> land on KILL
    prog += jump(BPF_JMP | BPF_JEQ | BPF_K, nr, jt, 0)

# 5. clone3 check -> ENOSYS (skip ALLOW, land on ENOSYS)
prog += jump(BPF_JMP | BPF_JEQ | BPF_K, CLONE3_NR, 1, 0)

# 6. Return instructions
prog += stmt(BPF_RET | BPF_K, SECCOMP_RET_ALLOW)
prog += stmt(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | ENOSYS)
prog += stmt(BPF_RET | BPF_K, SECCOMP_RET_KILL)

sys.stdout.buffer.write(bytes(prog))
' > "$SECCOMP_BPF"
}

# ─── Proxy Setup (Layer 4, optional) ─────────────────────────────────────────

PROXY_PID=""
PROXY_CONF=""
PROXY_FILTER=""

cleanup() {
  if [[ -n "$PROXY_PID" ]]; then
    kill "$PROXY_PID" 2>/dev/null || true
    wait "$PROXY_PID" 2>/dev/null || true
  fi
  [[ -n "$PROXY_CONF" ]] && rm -f "$PROXY_CONF"
  [[ -n "$PROXY_FILTER" ]] && rm -f "$PROXY_FILTER"
  [[ -n "$SECCOMP_BPF" ]] && rm -f "$SECCOMP_BPF"
}
trap cleanup EXIT

if $NET_LIMIT && ! $LOCKDOWN; then
  PROXY_CONF=$(mktemp /tmp/agent-jail-proxy-XXXX.conf)
  PROXY_FILTER=$(mktemp /tmp/agent-jail-filter-XXXX.txt)

  # Write allowlist
  for pat in "${DEFAULT_ALLOWLIST[@]}"; do
    echo "$pat" >> "$PROXY_FILTER"
  done
  for pat in "${EXTRA_HOSTS[@]}"; do
    echo "$pat" >> "$PROXY_FILTER"
  done

  cat > "$PROXY_CONF" <<EOF
Port ${PROXY_PORT}
Listen 127.0.0.1
Timeout 600
MaxClients 20
LogLevel Error
FilterDefaultDeny Yes
Filter "${PROXY_FILTER}"
FilterURLs Off
FilterExtended On
EOF

  tinyproxy -c "$PROXY_CONF" &
  PROXY_PID=$!
  sleep 0.3

  # Verify tinyproxy started
  if ! kill -0 "$PROXY_PID" 2>/dev/null; then
    echo "Error: tinyproxy failed to start. Check config." >&2
    exit 1
  fi
fi

# ─── Generate seccomp filter ────────────────────────────────────────────────

if ! $NO_SECCOMP; then
  generate_seccomp_filter
fi

# ─── Build bwrap Command (Layers 1 + 2 + 6) ─────────────────────────────────

BWRAP_ARGS=()

# --- Layer 1: Filesystem ---

# Read-only base: entire host filesystem visible but not writable
BWRAP_ARGS+=(--ro-bind / /)

# Fresh tmpfs for temp dirs — prevents symlink race (TOCTOU) during mount setup
BWRAP_ARGS+=(--tmpfs /tmp)
BWRAP_ARGS+=(--tmpfs /run)

# Minimal /dev (null, zero, random, urandom only — no host device access)
BWRAP_ARGS+=(--dev /dev)

# Fresh procfs scoped to sandbox PID namespace.
# /proc/self/root points to sandbox root (not host) thanks to mount namespace.
BWRAP_ARGS+=(--proc /proc)

# --- Escape hardening: /sys read-only ---
# Writable /sys is dangerous: /sys/firmware/efi/efivars can brick UEFI,
# /sys/fs/cgroup can escape cgroup restrictions. Override the --ro-bind / /
# with an explicit read-only bind to ensure /sys is never writable.
# (bwrap's --ro-bind / / already makes it read-only, but we make it explicit
# and could replace with --tmpfs /sys if /sys access is not needed at all.)

# --- Home directory: tmpfs base with selective layering ---

BWRAP_ARGS+=(--tmpfs "$HOME")

# AI tool dirs: read-write (agent needs to write state here)
for dir in "${AI_TOOL_DIRS[@]}"; do
  [[ -d "$HOME/$dir" ]] && BWRAP_ARGS+=(--bind "$HOME/$dir" "$HOME/$dir")
done

# Read-only dotfiles (config, git identity, etc.)
for entry in "${RO_HOME_ENTRIES[@]}"; do
  [[ -e "$HOME/$entry" ]] && BWRAP_ARGS+=(--ro-bind "$HOME/$entry" "$HOME/$entry")
done

# Toolchain directories: read-only bind for detected version managers
BWRAP_ARGS+=("${TOOLCHAIN_BINDS[@]}")

# Project directory: mounted AFTER --tmpfs $HOME so it isn't shadowed
# when the project lives under $HOME
if $LOCKDOWN; then
  BWRAP_ARGS+=(--ro-bind "$PROJECT_DIR" "$PROJECT_DIR")
else
  BWRAP_ARGS+=(--bind "$PROJECT_DIR" "$PROJECT_DIR")
fi

# --- Browser support (Layer 5, optional) ---

if $BROWSER; then
  # Chromium needs shared memory for IPC between processes
  BWRAP_ARGS+=(--dev-bind /dev/shm /dev/shm)
  # Playwright's bundled Chromium
  [[ -d "$HOME/.cache/ms-playwright" ]] && \
    BWRAP_ARGS+=(--ro-bind "$HOME/.cache/ms-playwright" "$HOME/.cache/ms-playwright")
  # npm/node cache may be needed for browser-tool
  [[ -d "$HOME/.cache/node" ]] && \
    BWRAP_ARGS+=(--ro-bind "$HOME/.cache/node" "$HOME/.cache/node")
  [[ -d "$HOME/.npm" ]] && \
    BWRAP_ARGS+=(--ro-bind "$HOME/.npm" "$HOME/.npm")
fi

# --- Namespace isolation ---

# Isolate PID namespace: sandbox cannot see or signal host processes
BWRAP_ARGS+=(--unshare-pid)
# Isolate UTS: sandbox gets its own hostname
BWRAP_ARGS+=(--unshare-uts)
# Isolate IPC: no shared memory segments with host
BWRAP_ARGS+=(--unshare-ipc)

# Lockdown: also isolate network (no connectivity at all)
if $LOCKDOWN; then
  BWRAP_ARGS+=(--unshare-net)
fi

# Kill sandbox if parent dies (no orphaned processes)
BWRAP_ARGS+=(--die-with-parent)
# New session: prevents TIOCSTI terminal injection (CVE-2017-5226),
# detaches controlling terminal, blocks leaked FD attacks via --new-session
BWRAP_ARGS+=(--new-session)

# Set initial working directory to the project
BWRAP_ARGS+=(--chdir "$PROJECT_DIR")

# --- Layer 6: seccomp filter ---

if ! $NO_SECCOMP && [[ -n "$SECCOMP_BPF" ]]; then
  # --seccomp FD reads raw BPF bytecode from the given file descriptor.
  # We use FD 10 via shell redirection (10< file) — see exec section below.
  BWRAP_ARGS+=(--seccomp 10)
fi

# --- Layer 2: Environment control ---

# Start with empty environment — nothing leaks from host shell
BWRAP_ARGS+=(--clearenv)

# Minimal required env vars
BWRAP_ARGS+=(--setenv HOME "$HOME")
SANDBOX_PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$HOME/.local/bin:$HOME/.cargo/bin"
[[ -n "$TOOLCHAIN_PATH" ]] && SANDBOX_PATH="${TOOLCHAIN_PATH}$SANDBOX_PATH"
BWRAP_ARGS+=(--setenv PATH "$SANDBOX_PATH")
BWRAP_ARGS+=(--setenv TERM "${TERM:-xterm}")
BWRAP_ARGS+=(--setenv HOSTNAME ai-sandbox)
BWRAP_ARGS+=(--setenv LANG "${LANG:-C.UTF-8}")

# Browser support env
if $BROWSER; then
  BWRAP_ARGS+=(--setenv PLAYWRIGHT_CHROMIUM_SANDBOX 0)
fi

# Proxy env vars (only if proxy is active)
if $NET_LIMIT && ! $LOCKDOWN; then
  BWRAP_ARGS+=(--setenv http_proxy "http://127.0.0.1:${PROXY_PORT}")
  BWRAP_ARGS+=(--setenv https_proxy "http://127.0.0.1:${PROXY_PORT}")
  BWRAP_ARGS+=(--setenv HTTP_PROXY "http://127.0.0.1:${PROXY_PORT}")
  BWRAP_ARGS+=(--setenv HTTPS_PROXY "http://127.0.0.1:${PROXY_PORT}")
fi

# Forward user-requested env vars (with blocklist enforcement)
is_blocked() {
  local var="$1"
  for blocked in "${ENV_BLOCKLIST[@]}"; do
    [[ "$var" == "$blocked" ]] && return 0
  done
  return 1
}

for var in "${EXTRA_ENVS[@]}"; do
  if is_blocked "$var"; then
    echo "Warning: refusing to forward blocked env var: $var" >&2
    continue
  fi
  if [[ -n "${!var:-}" ]]; then
    BWRAP_ARGS+=(--setenv "$var" "${!var}")
  else
    echo "Warning: env var $var is not set, skipping" >&2
  fi
done

# --- Command separator ---
BWRAP_ARGS+=(-- "${USER_CMD[@]}")

# ─── Build Full Command (Layer 3: Resource Limits) ───────────────────────────

PRLIMIT_CMD=(
  prlimit
    "--nproc=${NPROC_LIMIT}"    # Max processes (prevents fork bombs)
    "--nofile=${NOFILE_LIMIT}"  # Max open file descriptors
    "--core=0"                  # No core dumps (may contain secrets)
  --
  bwrap "${BWRAP_ARGS[@]}"
)

# ─── Dry Run ─────────────────────────────────────────────────────────────────

if $DRY_RUN; then
  echo "# agent-jail.sh v${VERSION} dry run"
  echo "# Project: $PROJECT_DIR"
  echo "# Command: ${USER_CMD[*]}"
  echo "# Lockdown: $LOCKDOWN"
  echo "# Browser: $BROWSER"
  echo "# Net-limit: $NET_LIMIT"
  echo "# Seccomp: $( $NO_SECCOMP && echo disabled || echo enabled )"
  echo ""

  if $NET_LIMIT && ! $LOCKDOWN; then
    echo "# Proxy allowlist:"
    cat "$PROXY_FILTER" | sed 's/^/#   /'
    echo ""
  fi

  # Print the full command
  if command -v systemd-run &>/dev/null && systemctl --user is-system-running &>/dev/null 2>&1; then
    echo "systemd-run --user --scope --quiet \\"
    echo "  -p MemoryMax=${MEMORY_LIMIT} \\"
    echo "  -p MemorySwapMax=0 \\"
    echo "  -p TasksMax=${NPROC_LIMIT} \\"
    echo "  -- \\"
  fi
  printf '%q ' "${PRLIMIT_CMD[@]}"
  echo ""

  if ! $NO_SECCOMP; then
    echo ""
    echo "# Seccomp: $(wc -c < "$SECCOMP_BPF") bytes, $(( $(wc -c < "$SECCOMP_BPF") / 8 )) BPF instructions"
    echo "# Blocked syscalls: ptrace, bpf, mount, umount2, pivot_root, unshare, setns,"
    echo "#   init_module, finit_module, delete_module, kexec_load, kexec_file_load,"
    echo "#   reboot, swapon, swapoff, settimeofday, clock_settime, acct, quotactl,"
    echo "#   add_key, request_key, keyctl, perf_event_open, kcmp, userfaultfd,"
    echo "#   io_uring_setup, io_uring_enter, io_uring_register"
    echo "# clone3 -> ENOSYS (glibc falls back to clone)"
  fi
  exit 0
fi

# ─── Execute (Layer 3: cgroup memory limit via systemd-run if available) ─────

# Build the final exec command. If seccomp is enabled, we need to open the BPF
# file on FD 10 so bwrap can read it via --seccomp 10.

run_sandbox() {
  if ! $NO_SECCOMP && [[ -n "$SECCOMP_BPF" ]]; then
    exec 10< "$SECCOMP_BPF"
  fi
  exec "${PRLIMIT_CMD[@]}"
}

if command -v systemd-run &>/dev/null && systemctl --user is-system-running &>/dev/null 2>&1; then
  if ! $NO_SECCOMP && [[ -n "$SECCOMP_BPF" ]]; then
    exec systemd-run --user --scope --quiet \
      -p "MemoryMax=${MEMORY_LIMIT}" \
      -p "MemorySwapMax=0" \
      -p "TasksMax=${NPROC_LIMIT}" \
      -- bash -c 'exec 10< "$1"; shift; exec "$@"' _ "$SECCOMP_BPF" "${PRLIMIT_CMD[@]}"
  else
    exec systemd-run --user --scope --quiet \
      -p "MemoryMax=${MEMORY_LIMIT}" \
      -p "MemorySwapMax=0" \
      -p "TasksMax=${NPROC_LIMIT}" \
      -- "${PRLIMIT_CMD[@]}"
  fi
else
  run_sandbox
fi
```

## 2. The `tiny-jail.sh` Script

A minimal, heavily commented alternative for understanding the core sandbox. No proxy, no browser, no seccomp — but includes systemd-run cgroup limits when available.

```bash
#!/usr/bin/env bash
# tiny-jail.sh — Minimal AI agent sandbox using bubblewrap
# Usage: tiny-jail.sh [<project-dir>] [-- <command> [args...]]
#
# This is the simplest useful sandbox: namespace isolation + env control +
# resource limits + cgroup memory limits. ~50 lines of logic. Read agent-jail.sh for the full version.
set -euo pipefail

# ─── Parse arguments ─────────────────────────────────────────────────────────

# If first arg is "--", no project dir was given
if [[ "${1:-}" == "--" ]]; then
  PROJECT_DIR="$(pwd)"
  shift
else
  PROJECT_DIR="${1:-$(pwd)}"
  [[ $# -gt 0 ]] && shift
  [[ "${1:-}" == "--" ]] && shift
fi
PROJECT_DIR="$(realpath "$PROJECT_DIR")"

# Default command is bash
CMD=("${@:-bash}")

# ─── Detect toolchain directories ───────────────────────────────────────────
# Bind-mount well-known toolchain dirs (read-only) and extend PATH so that
# tools like claude/node/python are available both as direct commands and
# inside interactive bash sessions.

TOOLCHAIN_BINDS=()
TOOLCHAIN_PATH=""

# Well-known toolchain directories under $HOME and their bin subdirectories.
# Format: "dir:relative/bin/path" — if bin path is empty, we search for it.
KNOWN_TOOLCHAINS=(
  ".nvm:versions/node/*/bin"
  ".volta:bin"
  ".fnm:node-versions/*/installation/bin"
  ".local/share/mise:installs/*/latest/bin"
  ".deno:bin"
)

for entry in "${KNOWN_TOOLCHAINS[@]}"; do
  tc_dir="${entry%%:*}"
  bin_pattern="${entry#*:}"
  tc_full="$HOME/$tc_dir"

  [[ -d "$tc_full" ]] || continue
  TOOLCHAIN_BINDS+=(--ro-bind "$tc_full" "$tc_full")

  # Resolve bin directories via glob (most recent / highest version last)
  for bin_dir in $tc_full/$bin_pattern; do
    [[ -d "$bin_dir" ]] && TOOLCHAIN_PATH="$bin_dir:$TOOLCHAIN_PATH"
  done
done

# Allocate a PTY so bash gets job control despite --new-session (setsid)
if [[ -t 0 ]]; then
  CMD=(script -qc "$(printf '%q ' "${CMD[@]}")" /dev/null)
fi

# ─── Run the sandbox ─────────────────────────────────────────────────────────

SANDBOX_PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$HOME/.local/bin:$HOME/.cargo/bin"
[[ -n "$TOOLCHAIN_PATH" ]] && SANDBOX_PATH="${TOOLCHAIN_PATH}$SANDBOX_PATH"

BWRAP_CMD=(
  bwrap
    --ro-bind / /
    --tmpfs /tmp
    --tmpfs /run
    --dev /dev
    --proc /proc
    --tmpfs "$HOME"
    --ro-bind "$HOME/.gitconfig" "$HOME/.gitconfig"
    --ro-bind "$HOME/.config" "$HOME/.config"
    --bind "$HOME/.claude" "$HOME/.claude"
    --ro-bind "$HOME/.claude.json" "$HOME/.claude.json"
    --ro-bind "$HOME/.local" "$HOME/.local"
    "${TOOLCHAIN_BINDS[@]}"
    --bind "$PROJECT_DIR" "$PROJECT_DIR"
    --unshare-pid
    --unshare-uts
    --unshare-ipc
    --die-with-parent
    --new-session
    --chdir "$PROJECT_DIR"
    --clearenv
    --setenv HOME "$HOME"
    --setenv PATH "$SANDBOX_PATH"
    --setenv TERM "${TERM:-xterm}"
    --setenv HOSTNAME ai-sandbox
    -- "${CMD[@]}"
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

**What it does (line by line):**

| Lines | Purpose |
|---|---|
| `prlimit --nproc=4096 --nofile=65536 --core=0` | Prevent fork bombs (4096 max processes), FD exhaustion (65536 limit), and core dumps (secrets) |
| `--ro-bind / /` | Mount entire host filesystem read-only as the sandbox base |
| `--tmpfs /tmp`, `--tmpfs /run` | Fresh temp dirs per session (prevents TOCTOU symlink races) |
| `--dev /dev` | Minimal device nodes (null, zero, random — no host devices) |
| `--proc /proc` | Fresh procfs scoped to PID namespace (`/proc/self/root` = sandbox root) |
| `--tmpfs "$HOME"` | Empty home, then layer dotfiles on top |
| `--ro-bind ~/.gitconfig`, `~/.config` | Git identity and tool config (read-only) |
| `--bind ~/.claude` | Claude Code state (read-write, agent needs this) |
| `--ro-bind ~/.claude.json` | Claude Code configuration file (read-only, needed for auth) |
| `--ro-bind ~/.local` | User-local binaries and tool installations (read-only, covers `~/.local/bin` symlinks and `~/.local/share/claude`) |
| `KNOWN_TOOLCHAINS` + `TOOLCHAIN_BINDS` | Auto-detect and read-only bind-mount version manager dirs (nvm, volta, fnm, mise, deno) with PATH extension |
| `--bind "$PROJECT_DIR" ...` | Mount project directory read-write **after** `--tmpfs $HOME` so it isn't shadowed when project lives under `$HOME` |
| `--unshare-pid --unshare-uts --unshare-ipc` | Isolate processes, hostname, and IPC from host |
| `--die-with-parent` | Kill sandbox if parent dies |
| `--new-session` | Prevent terminal injection (TIOCSTI), detach controlling terminal |
| `--chdir "$PROJECT_DIR"` | Start shell in the project directory instead of empty `$HOME` |
| `--clearenv` + `--setenv` | Start with empty env, set only what's needed (PATH includes detected toolchain dirs) |
| `systemd-run --user --scope -p MemoryMax=2G ...` | cgroup memory limit (2 GB, no swap); graceful fallback to prlimit-only if systemd unavailable |

**Usage:**

```bash
chmod +x tiny-jail.sh

# Run Claude Code (OAuth credentials are available via ~/.claude and ~/.claude.json bind mounts)
./tiny-jail.sh ~/Projects/myapp -- claude --dangerously-skip-permissions

# Drop into a sandboxed shell (starts in project dir)
./tiny-jail.sh ~/Projects/myapp

# Shorthand: skip project dir, use cwd
./tiny-jail.sh -- claude --dangerously-skip-permissions

# To use API key auth instead of OAuth, forward the env var explicitly:
./tiny-jail.sh ~/Projects/myapp -- env ANTHROPIC_API_KEY=sk-... claude --bare
```

## 3. Usage Examples

### Run Claude Code in the sandbox

```bash
# Basic: sandbox with env var forwarding
./agent-jail.sh --env ANTHROPIC_API_KEY ~/Projects/myapp -- claude --dangerously-skip-permissions

# With network filtering (advisory proxy)
./agent-jail.sh --env ANTHROPIC_API_KEY --net-limit ~/Projects/myapp -- claude --dangerously-skip-permissions

# Allow extra host through the proxy
./agent-jail.sh --env ANTHROPIC_API_KEY --net-limit \
  --allow-host '^api\.openai\.com$' \
  ~/Projects/myapp -- claude --dangerously-skip-permissions
```

### Run OpenAI Codex

```bash
./agent-jail.sh --env OPENAI_API_KEY ~/Projects/myapp -- codex
```

### Run browser-tool inside the sandbox

```bash
# --browser: mounts /dev/shm, Playwright cache, disables Chromium's internal sandbox
./agent-jail.sh --browser ~/Projects/myapp -- browser-tool launch "https://example.com" -s "h1" --markdown
```

### Lockdown mode (untrusted workload)

```bash
# Project mounted read-only, network fully isolated
./agent-jail.sh --lockdown ~/Projects/untrusted-code
```

### Debug inside the sandbox

```bash
# Disable seccomp so strace/gdb work
./agent-jail.sh --no-seccomp ~/Projects/myapp -- strace -f ls
```

### Inspect what the sandbox would do

```bash
./agent-jail.sh --dry-run --browser --net-limit --env ANTHROPIC_API_KEY ~/Projects/myapp -- claude
```

### Forward multiple env vars

```bash
./agent-jail.sh --env ANTHROPIC_API_KEY --env GITHUB_TOKEN --env NODE_EXTRA_CA_CERTS ~/Projects/myapp
```

## 4. Dependency Checklist

| Dependency | Required | Install | Notes |
|---|---|---|---|
| `bubblewrap` (bwrap) | Yes | `apt install bubblewrap` / `pacman -S bubblewrap` | Core sandbox mechanism |
| `prlimit` | Yes | Part of `util-linux` (pre-installed on all distros) | Resource limits |
| `python3` | Yes (for seccomp) | Pre-installed on all distros | Generates seccomp BPF filter. Not needed with `--no-seccomp` |
| `tinyproxy` | Only with `--net-limit` | `apt install tinyproxy` / `pacman -S tinyproxy` | Advisory egress proxy |
| `systemd-run` | No (optional) | Part of `systemd` (pre-installed on most distros) | cgroup memory limits; graceful fallback if unavailable |
| Linux kernel 5.10+ | Yes | — | bwrap user namespaces. Kernel 5.13+ for future Landlock layer |

### Verify your system

```bash
# Check all dependencies
for cmd in bwrap prlimit python3; do
  command -v $cmd &>/dev/null && echo "OK: $cmd" || echo "MISSING: $cmd"
done
command -v tinyproxy &>/dev/null && echo "OK: tinyproxy (optional)" || echo "INFO: tinyproxy not installed (needed for --net-limit)"
uname -r  # kernel version
```

## 5. Known Limitations

Mapped to the threat model from JAIL.md:

| Threat | Severity | Protection | Gap |
|---|---|---|---|
| **Credential exfiltration (filesystem)** | Critical | $HOME is tmpfs; .ssh/.gnupg/.aws never mounted | Host `/` is visible read-only — secrets outside $HOME (e.g., `/etc/`) can be read |
| **Credential exfiltration (env vars)** | Critical | `--clearenv` + explicit allowlist + blocklist enforcement | User must remember `--env` for needed vars |
| **Destructive file operations** | High | Project dir is the only writable host path; $HOME is tmpfs | Agent can destroy project files. Git is the real safety net. |
| **Network data leak** | High | `--net-limit` proxy filters by hostname | **Advisory only** — programs can bypass `http_proxy` and connect directly |
| **Sandbox escape (/proc, symlinks)** | Medium | Mount namespace + read-only `/` + seccomp blocks `unshare`/`setns`/`mount` | No Landlock yet — symlink tricks within writable mounts theoretically possible |
| **Resource exhaustion** | Medium | prlimit + cgroup limits + seccomp blocks `io_uring` | cgroup requires systemd user session |
| **Process interference (ptrace)** | Low | PID namespace + seccomp blocks `ptrace`/`bpf`/`perf_event_open` | `--no-seccomp` disables this protection |
| **Abstract Unix sockets** | Low | Only mitigated in lockdown (`--unshare-net`) | Shared network namespace exposes D-Bus, X11 sockets to sandbox |

### What this does NOT protect against

- **Direct socket connections bypassing the proxy** — `--net-limit` is advisory. Use `--lockdown` for hard network isolation.
- **Kernel exploits** — this is a process sandbox, not a VM. A kernel vulnerability can escape any namespace.
- **Data exfiltration via the project directory** — if the agent writes secrets to project files, they persist after exit.
- **Abstract Unix sockets** — when not using `--lockdown`, D-Bus and X11 sockets on the host are reachable from the sandbox via abstract socket namespace.

## 6. Future Improvements

### Next: Landlock Helper (moderate effort)

A Python script (`landlock_helper.py` from BWRAP-HARDENING.md Section 3) that applies Landlock V1+ filesystem restrictions after bwrap sets up namespaces. This closes:
- `/proc` escape routes
- Symlink traversal within writable mounts
- Acts as insurance against namespace bugs

Integration: `bwrap ... -- python3 landlock_helper.py <command>`

### Later: Enforced Network Proxy (significant effort)

Replace advisory tinyproxy with `--unshare-net` + `slirp4netns` + tinyproxy. This makes network filtering non-bypassable at the namespace level. Requires PID coordination between bwrap, slirp4netns, and nsenter (see BWRAP-HARDENING.md Section 2, Approach C).

### Hardening layer summary

| Layer | Status | Effort | Threat Coverage |
|---|---|---|---|
| Namespaces (bwrap) | Implemented | — | Filesystem, process, IPC isolation |
| Env control (clearenv) | Implemented | — | Credential exfiltration (env vars) |
| Resource limits (prlimit + cgroup) | Implemented | — | Fork bombs, OOM, FD exhaustion |
| Seccomp | Implemented | — | ptrace, module loading, namespace escape, io_uring |
| Advisory proxy (tinyproxy) | Implemented (--net-limit) | — | Network leak (most tools) |
| Landlock | Not yet | Moderate | Sandbox escape hardening (defense-in-depth) |
| Enforced proxy (slirp4netns) | Not yet | Significant | Network leak (all traffic) |

## Sources

- JAIL.md — threat model and architecture
- SANDBOX-COMPAT.md — browser and env var compatibility
- BWRAP-HARDENING.md — hardening layers, Landlock helper, proxy options, seccomp compatibility
- bwrap(1) — https://manpages.debian.org/testing/bubblewrap/bwrap.1.en.html
- tinyproxy — https://tinyproxy.github.io/
- prlimit(1) — https://man7.org/linux/man-pages/man1/prlimit.1.html
- Linux seccomp BPF — https://www.kernel.org/doc/html/latest/userspace-api/seccomp_filter.html
