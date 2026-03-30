# Bug: sandbox opens in home directory instead of project directory

## Role

You are a Linux systems engineer with expertise in sandboxing, bubblewrap (`bwrap`), namespace isolation, and shell scripting.

## Context

You are working on two bubblewrap-based sandbox scripts for running AI agent tools (like `claude`) in an isolated environment:

- `0003-agent-jail/tiny-jail.sh` — minimal version
- `0003-agent-jail/agent-jail.sh` — full version with seccomp, proxy, browser support

## Bug report

### Issue 1: shell starts in `$HOME` instead of `PROJECT_DIR`

When running either script without specifying a project directory:

```
<USER>@<HOST> ~/Projects/<REPO> (main)> ./0003-agent-jail/tiny-jail.sh
```

The sandbox opens a shell in `$HOME` (an empty tmpfs). The project files are bind-mounted at `PROJECT_DIR` but the working directory is not set to it, so the user lands in an empty home directory with no visible project files.

Expected: the shell should `cd` into `PROJECT_DIR` so the user (or agent) immediately sees the project files.

### Issue 2: `claude` asks for login inside the sandbox

When running `claude` inside the sandbox, it prompts for login even though the user is already authenticated on the host. This suggests that the credentials/session files claude needs are not accessible inside the sandbox.

### Issue 3: realpath: missing operand
This only happening with `tini-jail.sh`

```
./0003-agent-jail/tiny-jail.sh -- claude
realpath: missing operand
Try 'realpath --help' for more information.
```
## Diagnosis hints

1. **No `--chdir`:** bwrap supports `--chdir <dir>` to set the initial working directory. Neither script uses it, so the shell starts in `$HOME` (which is an empty tmpfs).

2. **Claude credentials:** Claude stores authentication state under `$HOME/.claude`. This directory is already bind-mounted read-write via `--bind "$HOME/.claude" "$HOME/.claude"`. Investigate whether claude also reads credentials from other locations (e.g. `$HOME/.config/claude/`, system keyring, or environment variables like `CLAUDE_API_KEY`).

## Task

Fix both `tiny-jail.sh` and `agent-jail.sh` so that:

1. The sandbox shell starts in `PROJECT_DIR`.
2. `claude` can authenticate without prompting for login (using existing host credentials).

## Constraints

- Keep the fix minimal.
- The fix should be consistent across both scripts.
- Do not mount sensitive directories (`.ssh`, `.gnupg`, `.aws`) to solve the credentials issue.

## Root cause

**Issue 1:** Two problems. (a) No `--chdir` — bwrap defaults to `$HOME`. (b) `--bind "$PROJECT_DIR" "$PROJECT_DIR"` was placed *before* `--tmpfs "$HOME"` in the bwrap arg order. Since the project lives under `$HOME`, the tmpfs overlay shadows the project bind. Fix: move the project bind after all `$HOME` mounts and add `--chdir "$PROJECT_DIR"`.

**Issue 2:** Claude reads config from `$HOME/.claude.json` (a file at `$HOME` root, separate from `$HOME/.claude/`). `--tmpfs $HOME` wipes it. Fix: bind-mount `$HOME/.claude.json` read-only.

**Issue 3:** Running `./tiny-jail.sh -- claude` sets `PROJECT_DIR="--"`, then `realpath "--"` fails because realpath interprets it as end-of-options. Fix: check if `$1` is `--` before treating it as a project dir.
