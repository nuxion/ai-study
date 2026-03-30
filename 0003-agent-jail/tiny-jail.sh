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
