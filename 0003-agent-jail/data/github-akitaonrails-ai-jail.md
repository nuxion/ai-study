# ai-jail

Source: https://github.com/akitaonrails/ai-jail

## Summary

Multi-OS sandbox wrapper for AI coding agents. Written in Rust. Linux uses bubblewrap + Landlock LSM + seccomp-bpf. macOS uses sandbox-exec (Seatbelt).

## Linux Defense-in-Depth Layers

1. **Namespace isolation (bwrap)**: PID, UTS, IPC, mount namespaces. Network namespace in lockdown.
2. **Landlock LSM (V3 filesystem + V4 network)**: VFS-level access control independent of mount namespaces. V3 on Linux 6.2+, V4 on 6.5+ for network restrictions.
3. **Seccomp-bpf**: Blocks ~30 dangerous syscalls (module loading, ptrace, bpf, namespace escape). Lockdown blocks additional syscalls.
4. **Resource limits**: RLIMIT_NPROC (4096/1024), RLIMIT_NOFILE (65536/4096), RLIMIT_CORE=0. Prevents fork bombs.
5. **Sensitive /sys masking**: tmpfs overlays hide /sys/firmware, /sys/kernel/security, etc.

## Filesystem Model
- /usr, /etc, /opt, /sys: read-only
- /tmp, /run: tmpfs (fresh per session)
- $HOME: tmpfs with selective dotfile layering
- Project directory: read-write (read-only in lockdown)
- Sensitive dirs never mounted: .gnupg, .aws, .ssh, .mozilla
- AI tool dirs mounted read-write: .claude, .codex, .aider, .config, .cargo, .cache

## Lockdown Mode
- Project read-only
- No GPU, Docker, display, mise
- $HOME as bare tmpfs
- --clearenv with minimal allowlist
- --unshare-net + --new-session

## Config
- Per-project `.ai-jail` config file
- Simple TOML-like format
- Supports --dry-run for inspection

## Installation
- Homebrew, cargo install, mise, Nix flake, or prebuilt binaries
- Dependency: bubblewrap (bwrap) on Linux
