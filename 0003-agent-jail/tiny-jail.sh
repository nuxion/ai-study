#!/usr/bin/env bash
# tiny-jail.sh — Minimal AI agent sandbox using bubblewrap
# Usage: tiny-jail.sh [<project-dir>] [-- <command> [args...]]
#
# This is the simplest useful sandbox: namespace isolation + env control +
# resource limits + cgroup memory limits. ~50 lines of logic. Read agent-jail.sh for the full version.
set -euo pipefail

# ─── Parse arguments ─────────────────────────────────────────────────────────

PROJECT_DIR="${1:-$(pwd)}"
PROJECT_DIR="$(realpath "$PROJECT_DIR")"
[[ $# -gt 0 ]] && shift

# Skip the "--" separator if present
[[ "${1:-}" == "--" ]] && shift

# Default command is bash
CMD=("${@:-bash}")

# Allocate a PTY so bash gets job control despite --new-session (setsid)
if [[ -t 0 ]]; then
  CMD=(script -qc "$(printf '%q ' "${CMD[@]}")" /dev/null)
fi

# ─── Run the sandbox ─────────────────────────────────────────────────────────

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
