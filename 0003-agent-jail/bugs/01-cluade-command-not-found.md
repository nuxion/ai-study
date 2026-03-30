# Bug: command not found inside bubblewrap sandbox

## Role

You are a Linux systems engineer with expertise in sandboxing, bubblewrap (`bwrap`), namespace isolation, and shell scripting.

## Context

You are working on two bubblewrap-based sandbox scripts for running AI agent tools (like `claude`) in an isolated environment:

- `0003-agent-jail/tiny-jail.sh` — minimal version (~70 lines)
- `0003-agent-jail/agent-jail.sh` — full version with seccomp, proxy, browser support

Both scripts share the same bug.

## Bug report

When running either sandbox script with an explicit command, the shell inside the sandbox cannot find it:

```
# tiny-jail.sh
<USER>@<HOST> ~/Projects/<REPO> (main)> 0003-agent-jail/tiny-jail.sh /home/<USER>/Projects/<REPO>/ -- claude
sh: line 1: claude: command not found

# agent-jail.sh (same error)
<USER>@<HOST> ~/Projects/<REPO> (main)> 0003-agent-jail/agent-jail.sh /home/<USER>/Projects/<REPO>/ -- claude
sh: line 1: claude: command not found
```

Another issue: 
```
./0003-agent-jail/tiny-jail.sh -- claude
realpath: missing operand
```
The command `claude` is installed and works correctly outside the sandbox.

### Additional observation

The current fix only resolves the command when it is passed directly after `--`. If the user enters the sandbox with `bash` (the default) and then tries to run the command interactively, it still fails:

```
<USER>@<HOST> ~/Projects/<REPO> (main)> ./0003-agent-jail/agent-jail.sh ~/Projects/<REPO>/ -- bash
[<USER>@<HOST> ~]$ claude
bash: claude: command not found
```

But passing the command directly works:

```
<USER>@<HOST> ~/Projects/<REPO> (main)> ./0003-agent-jail/agent-jail.sh ~/Projects/<REPO>/ -- claude
# works
```

This means the fix needs to resolve the toolchain path and `PATH` unconditionally, not only when the command is explicitly passed after `--`.

## Diagnosis hints

Focus on two areas shared by both scripts:

1. **`--clearenv` + hardcoded `PATH`:** Both scripts set `PATH` to standard system directories plus `$HOME/.local/bin` and `$HOME/.cargo/bin`. If the target command is installed via a Node.js version manager (nvm, volta, fnm) or another toolchain that places binaries elsewhere under `$HOME`, it won't be resolved.

2. **`--tmpfs $HOME`:** Both scripts replace the entire home directory with an empty tmpfs, then selectively re-bind a few entries. In `tiny-jail.sh` only `.gitconfig`, `.config`, and `.claude` are re-bound. In `agent-jail.sh` the lists are defined by `AI_TOOL_DIRS` and `RO_HOME_ENTRIES`. In both cases, toolchain subtrees under `$HOME` (e.g. `.nvm`, `.volta`, `.fnm`) become invisible inside the sandbox.

3. **Fix is command-specific, not environment-wide:** The current resolution logic only inspects the command passed after `--`. When the user enters an interactive `bash` session (the default), the sandboxed `PATH` and bind mounts don't include the toolchain, so any command installed there remains invisible.

## Task

Diagnose the root cause and fix both `tiny-jail.sh` and `agent-jail.sh` so that commands installed via common toolchain managers (nvm, volta, fnm, mise, etc.) are available inside the sandbox, both when passed directly after `--` and when invoked interactively from within a `bash` session.

## Constraints

- Keep the fix minimal. Don't open more filesystem surface than necessary.
- Any additional bind mounts for toolchain paths must be **read-only**.
- The fix must not break the default case (no command argument, falls back to `bash`).
- Prefer a generic approach: detect well-known toolchain directories under `$HOME` that exist on the host (e.g. `.nvm`, `.volta`, `.fnm`, `.local/share/mise`) and bind-mount them read-only, adding their bin directories to the sandboxed `PATH`. This ensures the tools are available regardless of how the user enters the sandbox.
- The fix should be consistent across both scripts. Apply the same strategy to `tiny-jail.sh` and `agent-jail.sh`.

## Root cause

`claude` is a symlink at `$HOME/.local/bin/claude` -> `$HOME/.local/share/claude/versions/<version>`. `--tmpfs $HOME` wipes both the symlink and its target. Fix: bind-mount `$HOME/.local` read-only.
