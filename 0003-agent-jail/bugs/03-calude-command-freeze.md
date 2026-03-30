# Bug: Terminal freezes when running Claude Code inside the jail

## Summary

Running `claude` inside the jailed environment causes the entire terminal session to become unresponsive (frozen). The process must be killed externally.

## Steps to reproduce

1. Start the jail environment.
2. Launch `claude` (Claude Code CLI) from inside the jail.
3. Interact with the CLI or wait for it to render output.
4. The terminal becomes completely unresponsive — no input is accepted, no output appears.

## Expected behavior

Claude Code should run interactively inside the jail, accepting input and rendering output normally.

## Actual behavior

The terminal freezes. No further keystrokes are processed and the session must be terminated from outside.

## Hypothesis

The freeze is likely caused by a conflict between Claude Code's terminal rendering (likely using a TUI library that relies on raw/alternate-screen mode, escape sequences, or pty features) and the constrained terminal environment inside the jail. Possible contributing factors:

- **Missing pseudo-terminal (pty) allocation:** Claude Code may require a proper pty. If the jail does not allocate one (or blocks `openpty`/`posix_openpt` via seccomp), the TUI library may block on a write or ioctl.
- **Seccomp filtering terminal ioctls:** calls like `ioctl(TIOCGWINSZ)` (get window size), `TIOCSCTTY` (set controlling terminal), or `TCSETS`/`TCGETS` (termios) may be blocked, causing the rendering loop to hang.
- **Tmux nested session issues:** if the jail runs inside tmux and Claude Code also tries to detect or interact with tmux (e.g., checking `$TMUX`, writing to the tmux control socket), the nested setup may deadlock.
- **Missing `/dev/tty` or `/dev/pts/*`:** the jail filesystem may not expose the necessary device nodes for terminal I/O.

## Suggested investigation

1. Run `strace -f -e trace=ioctl,write,openat claude` inside the jail to identify where the process blocks.
2. Check whether `/dev/tty` and `/dev/pts/` are available and functional inside the jail.
3. Review the seccomp profile for blocked syscalls related to terminal handling (`ioctl`, `openat` on `/dev/ptmx`).
4. Test running Claude Code with a dumb terminal (`TERM=dumb claude`) to bypass TUI rendering.
5. Test outside of tmux to isolate whether the issue is tmux-specific.
