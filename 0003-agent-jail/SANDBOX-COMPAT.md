# Sandbox Compatibility: Browser & Environment Variables

Evaluation of Option A (ai-jail) and Option B (custom bwrap script) from JAIL.md, focused on headless browser compatibility and environment variable handling.

## 1. Headless Browser Compatibility

### What browser-tool Needs

[browser-tool](https://github.com/nuxion/browser-tool/) is a Node.js CLI that uses Playwright to launch headless Chromium. Key system requirements:

| Requirement | Why | Impact on Sandbox |
|---|---|---|
| `/dev/shm` | Chromium uses shared memory for IPC between processes | Must be mounted or use `--disable-dev-shm-usage` |
| User namespaces / SUID sandbox | Chromium has its own sandbox (CLONE_NEWPID, seccomp) | Conflicts with outer bwrap namespaces — must disable Chromium's sandbox |
| `/tmp` (writable) | Chromium writes profiles, crash dumps, IPC sockets | Sandbox tmpfs works fine |
| Network access | browser-tool fetches URLs | Cannot use `--unshare-net` or lockdown mode |
| `clone()` syscall | Chromium spawns renderer/GPU processes | Must not be blocked by seccomp filter |
| `/proc` | Chromium reads `/proc/self/*` for sandbox detection | Must be mounted |

### The Nested Sandbox Problem

Chromium ships its own sandbox (SUID helper + seccomp + namespaces). When already running inside bwrap's namespaces, Chromium's sandbox fails because:
- It cannot create nested PID/user namespaces (blocked by the outer namespace or seccomp)
- The SUID `chrome_sandbox` helper won't work without proper capabilities

The standard solution is to **disable Chromium's internal sandbox** since the outer sandbox (bwrap) already provides isolation. Playwright supports this via `chromiumSandbox: false` or the `PLAYWRIGHT_CHROMIUM_SANDBOX=0` environment variable, which passes `--no-sandbox` to Chromium.

### Option A: ai-jail

ai-jail mounts `/dev/shm` by default and passes through display (X11/Wayland). However:
- Its seccomp filter blocks ~30 syscalls — some may conflict with Chromium's process model
- `--no-gpu` disables `/dev/nvidia*` and `/dev/dri` but headless Chromium uses software rendering, so this is fine
- `--no-display` disables X11/Wayland passthrough — irrelevant for headless mode

```bash
cd /home/nuxion/Projects/ai-study

# Run browser-tool inside ai-jail
# Chromium's own sandbox must be disabled (outer sandbox provides isolation)
PLAYWRIGHT_CHROMIUM_SANDBOX=0 ai-jail bash

# Inside the sandbox:
browser-tool launch "https://example.com" -s "h1" --markdown

# Or as a one-liner:
PLAYWRIGHT_CHROMIUM_SANDBOX=0 ai-jail -- browser-tool launch "https://example.com" -s "h1" --markdown
```

If seccomp blocks Chromium's process spawning:
```bash
# Disable seccomp (reduces defense depth, but bwrap + Landlock still active)
PLAYWRIGHT_CHROMIUM_SANDBOX=0 ai-jail --no-seccomp -- browser-tool launch "https://example.com" -s "h1"

# Inspect what ai-jail would do (without running)
ai-jail --dry-run --verbose bash
```

**Verdict**: Should work with `PLAYWRIGHT_CHROMIUM_SANDBOX=0`. May need `--no-seccomp` if ai-jail's seccomp filter blocks Chromium-required syscalls (needs testing). Network must remain available (no lockdown mode).

### Option B: Custom bwrap Script

Full control over what's mounted and which syscalls are allowed. No seccomp filter by default, so Chromium's process model is unhindered.

```bash
#!/bin/bash
# sandbox-browser.sh — bwrap wrapper for browser-tool
PROJECT_DIR="/home/nuxion/Projects/ai-study"
PLAYWRIGHT_CACHE="$HOME/.cache/ms-playwright"

exec bwrap \
  --ro-bind / / \
  --bind "$PROJECT_DIR" "$PROJECT_DIR" \
  --bind /tmp /tmp \
  --dev /dev \
  --dev-bind /dev/shm /dev/shm \
  --proc /proc \
  --tmpfs "$HOME" \
  --ro-bind "$HOME/.gitconfig" "$HOME/.gitconfig" \
  --ro-bind "$HOME/.config" "$HOME/.config" \
  --ro-bind "$PLAYWRIGHT_CACHE" "$PLAYWRIGHT_CACHE" \
  --bind "$HOME/.claude" "$HOME/.claude" \
  --unshare-pid \
  --unshare-uts \
  --unshare-ipc \
  --die-with-parent \
  --setenv HOME "$HOME" \
  --setenv PLAYWRIGHT_CHROMIUM_SANDBOX 0 \
  --setenv HOSTNAME ai-sandbox \
  -- "$@"
```

```bash
# Usage
chmod +x sandbox-browser.sh
./sandbox-browser.sh browser-tool launch "https://example.com" -s "h1" --markdown

# Run Claude Code with browser-tool available
./sandbox-browser.sh claude --dangerously-skip-permissions
```

**Verdict**: Works reliably. No seccomp means no syscall conflicts with Chromium. Less defense depth than ai-jail, but the explicit mount list prevents filesystem access outside allowed paths.

### Option C: Remote Debugging Port (Host Browser)

Instead of launching Chromium inside the sandbox, run Chromium on the **host** and connect from the sandbox via Chrome DevTools Protocol (CDP). browser-tool supports this natively with the `connect` command.

**How it works:**
1. Chromium runs on the host with `--remote-debugging-port=9222`
2. The sandboxed agent connects via TCP to `localhost:9222`
3. All browser rendering and network access happens on the host — the sandbox only sends CDP commands

```bash
# 1. Start Chromium on the host (outside the sandbox)
chromium --headless --remote-debugging-port=9222 &

# 2. Run the agent inside ai-jail — connect to host browser
ai-jail -- browser-tool connect "https://example.com" \
  --debug-url http://localhost:9222 \
  -s "article" --markdown

# Or with bwrap (no need for /dev/shm, Playwright cache, or PLAYWRIGHT_CHROMIUM_SANDBOX):
bwrap \
  --ro-bind / / \
  --bind "$PWD" "$PWD" \
  --tmpfs /tmp \
  --dev /dev \
  --proc /proc \
  --tmpfs "$HOME" \
  --bind "$HOME/.claude" "$HOME/.claude" \
  --ro-bind "$HOME/.config" "$HOME/.config" \
  --unshare-pid --unshare-uts --unshare-ipc \
  --die-with-parent \
  -- browser-tool connect "https://example.com" \
     --debug-url http://localhost:9222 \
     -s "h1" --markdown
```

**Pros:**
- No Chromium sandbox conflicts — browser runs unsandboxed on host
- No need to mount `/dev/shm`, Playwright cache, or GPU devices inside the sandbox
- Sandbox seccomp filter can be stricter (no clone/fork for Chromium renderer processes)
- Works with ai-jail in default mode and even with `--no-display`
- Can use any host browser (system Chromium, Chrome, etc.) — not tied to Playwright's bundled version
- Host browser can be reused across sandbox sessions (no cold start per invocation)

**Cons:**
- Requires starting the host browser manually (or via a systemd user service)
- The host browser has **full network access** — a compromised agent could use CDP to navigate to arbitrary URLs and exfiltrate data through the browser (e.g., POSTing to an attacker-controlled page)
- CDP connection from sandbox to host requires network access to `localhost:9222` — incompatible with `--unshare-net`
- Two processes to manage instead of one
- CDP exposes powerful APIs (execute JavaScript, access cookies, read page content) — the host browser becomes the agent's escape hatch to the network

**Security note:** This approach shifts the attack surface from "Chromium inside sandbox" to "unsandboxed browser controllable from sandbox." If network-based data leak is a concern (High severity in our threat model), this is **worse** than running Chromium inside the sandbox, because the host browser can reach any URL without sandbox network restrictions. It's best suited for workflows where network exfiltration is an accepted risk and the primary concern is filesystem/credential isolation.

**Verdict**: Simplest approach for browser compatibility — eliminates all Chromium-in-sandbox issues. But it opens a network exfiltration path through the host browser's CDP, so it's only appropriate when you already trust the agent's network behavior (or accept that risk).

## 2. Environment Variables

### Option A: ai-jail

**Default mode** — inherits the entire parent shell environment. All exported variables are visible inside the sandbox, including API keys and tokens.

**Lockdown mode** (`--lockdown`) — clears environment to a minimal allowlist:
- `PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin`
- `HOME=<home_dir>`
- `TERM` (if set in parent)
- `PS1` (prompt)

ai-jail does **not** expose `--setenv` or `--unsetenv` flags. The choice is binary: inherit all (default) or clear to minimal (lockdown).

```bash
cd /home/nuxion/Projects/ai-study

# Default: all env vars inherited (including ANTHROPIC_API_KEY, AWS_*, etc.)
ai-jail claude

# Lockdown: env cleared, but agent cannot use API keys or network
ai-jail --lockdown claude  # Likely unusable — no API key, no network

# Workaround: set only needed vars, then run
env -i \
  HOME="$HOME" \
  PATH="$PATH" \
  TERM="$TERM" \
  ANTHROPIC_API_KEY="$ANTHROPIC_API_KEY" \
  ai-jail bash

# Or export selectively before running
(
  unset AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN SSH_AUTH_SOCK
  ai-jail claude
)
```

**Gap**: There is no way to allow specific variables while blocking others without wrapping ai-jail in `env -i` or a subshell that unsets sensitive vars. This is the biggest ergonomic weakness.

### Option B: Custom bwrap Script

bwrap provides fine-grained env control:

| Flag | Effect |
|---|---|
| `--clearenv` | Remove all env vars (except `PWD`) |
| `--setenv VAR VALUE` | Set a specific variable |
| `--unsetenv VAR` | Remove a specific variable |

```bash
#!/bin/bash
# sandbox-agent.sh — bwrap wrapper with controlled env
PROJECT_DIR="/home/nuxion/Projects/ai-study"

exec bwrap \
  --ro-bind / / \
  --bind "$PROJECT_DIR" "$PROJECT_DIR" \
  --tmpfs /tmp \
  --dev /dev \
  --proc /proc \
  --tmpfs "$HOME" \
  --ro-bind "$HOME/.gitconfig" "$HOME/.gitconfig" \
  --ro-bind "$HOME/.config" "$HOME/.config" \
  --bind "$HOME/.claude" "$HOME/.claude" \
  --ro-bind "$HOME/.cache/ms-playwright" "$HOME/.cache/ms-playwright" \
  --unshare-pid \
  --unshare-uts \
  --unshare-ipc \
  --die-with-parent \
  --clearenv \
  --setenv HOME "$HOME" \
  --setenv PATH "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$HOME/.local/bin:$HOME/.cargo/bin" \
  --setenv TERM "$TERM" \
  --setenv ANTHROPIC_API_KEY "$ANTHROPIC_API_KEY" \
  --setenv PLAYWRIGHT_CHROMIUM_SANDBOX "0" \
  --setenv HOSTNAME "ai-sandbox" \
  -- "$@"
```

```bash
# Usage: only ANTHROPIC_API_KEY is passed, everything else is clean
./sandbox-agent.sh claude --dangerously-skip-permissions

# Add more vars as needed:
# --setenv GITHUB_TOKEN "$GITHUB_TOKEN" \
# --setenv NODE_EXTRA_CA_CERTS "/path/to/ca.pem" \
```

**Advantage**: `--clearenv` + explicit `--setenv` is the cleanest model. Sensitive variables like `AWS_SECRET_ACCESS_KEY`, `SSH_AUTH_SOCK`, and `GPG_AGENT_INFO` are never present unless explicitly added.

## 3. Summary: What Works and What Doesn't

| Capability | Option A: ai-jail | Option B: Custom bwrap | Option C: Remote CDP |
|---|---|---|---|
| Headless Chromium (browser-tool) | Works with `PLAYWRIGHT_CHROMIUM_SANDBOX=0`, may need `--no-seccomp` | Works out of the box (no seccomp by default) | N/A — browser runs on host |
| Headful browser | Works (display passthrough default on) | Needs explicit X11/Wayland bind-mounts | Host browser can be headful or headless |
| Pass specific env vars | No native support — workaround via `env -i` | `--setenv VAR VALUE` per variable | Same as whichever sandbox wraps the agent |
| Block specific env vars | No native support — workaround via subshell `unset` | `--clearenv` + allowlist via `--setenv` | Same as whichever sandbox wraps the agent |
| Lockdown + browser | Not possible (lockdown = no network) | Possible (no `--unshare-net`, but `--clearenv`) | Not possible (needs localhost:9222 access) |
| `/dev/shm` access | Mounted by default | Must add `--dev-bind /dev/shm /dev/shm` | Not needed inside sandbox |
| Playwright cache | Mounted via `$HOME` dotfile layering (read-only) | Must explicitly bind `~/.cache/ms-playwright` | Not needed inside sandbox |
| Sandbox seccomp compatibility | May need `--no-seccomp` for Chromium | No seccomp by default | No Chromium syscalls inside sandbox |
| Effort to set up | `cargo install ai-jail` — minimal | Write and maintain shell script — low-to-moderate | Start host browser + use ai-jail or bwrap — low |

## 4. Threat Model Comparison

Based on the threat categories from JAIL.md:

| Threat | Severity | Option A: ai-jail | Option B: Custom bwrap | Option C: Remote CDP |
|---|---|---|---|---|
| **Credential exfiltration** (read ~/.ssh, ~/.gnupg, ~/.aws) | Critical | Protected — sensitive dirs never mounted, $HOME replaced with tmpfs + selective layering | Protected only if script explicitly excludes them; `--ro-bind / /` exposes everything unless overridden with tmpfs | Same as whichever sandbox wraps the agent (A or B) |
| **Credential exfiltration** (env vars) | Critical | Weak — all env vars inherited by default; lockdown clears them but kills network | Strong — `--clearenv` + `--setenv` allowlist is precise | Same as wrapping sandbox; host browser env is separate |
| **Credential exfiltration** (VS Code sockets) | Critical | Partial — no specific VS Code hardening | Partial — same; needs manual socket cleanup | Same as wrapping sandbox |
| **Destructive file operations** (rm -rf ~/) | High | Protected — $HOME is tmpfs, only project dir is writable | Protected if script uses tmpfs for $HOME; `--ro-bind / /` prevents writes outside explicit bind mounts | Same as wrapping sandbox |
| **Destructive file operations** (outside project) | High | Protected — only project dir and AI tool dirs are writable | Depends on script — must explicitly limit writable mounts | Same as wrapping sandbox |
| **Network data leak** (exfiltration, curl\|bash) | High | Not mitigated (full network access); lockdown blocks all network but breaks agent | Not mitigated (full network access); would need `--unshare-net` which breaks agent | **Worse** — agent can exfiltrate data via CDP (navigate host browser to attacker URLs, POST data via JS execution) even if sandbox network is restricted |
| **Sandbox escape** (/proc/self/root, symlinks) | Medium | Mitigated — Landlock closes /proc escape routes and symlink tricks on top of bwrap | Partially mitigated — bwrap namespaces help, but no Landlock defense-in-depth | Same as wrapping sandbox |
| **Sandbox escape** (agent disables sandbox) | Medium | Mitigated — agent cannot modify ai-jail binary or config (outside sandbox) | Mitigated — agent cannot modify the wrapper script (outside sandbox) | Same; but agent could abuse CDP as an indirect escape channel |
| **Resource exhaustion** (fork bomb, OOM) | Medium | Mitigated — RLIMIT_NPROC=4096, RLIMIT_NOFILE=65536, RLIMIT_CORE=0 | Not mitigated unless script adds `prlimit` calls before exec | Host browser adds resource consumption outside sandbox limits |
| **Process interference** (ptrace, signals) | Low | Mitigated — seccomp blocks ptrace, bpf, module loading; PID namespace isolates processes | Partially mitigated — PID namespace isolates, but no seccomp to block ptrace | Same as wrapping sandbox; host browser is a separate process |

### Verdict

- **ai-jail** provides stronger protection against sandbox escape (Landlock), resource exhaustion (rlimits), and process interference (seccomp), but has a blind spot on **environment variable leakage**.
- **Custom bwrap** provides superior **env var control** (`--clearenv` + `--setenv`) and better Chromium compatibility (no seccomp conflicts), but lacks the defense-in-depth layers (Landlock, seccomp, rlimits) that ai-jail adds.
- **Remote CDP** is the easiest path for browser compatibility (zero Chromium-in-sandbox issues), but **introduces a network exfiltration channel** through the host browser's CDP. The agent can use `page.evaluate()` to run arbitrary JS in the host browser, effectively bypassing any sandbox network restrictions. This makes it the weakest option for the "network data leak" threat.
- For a workflow that combines AI agents with browser-tool, the **pragmatic choice** is: use ai-jail for its defense depth, wrap it with `env -i` to control environment variables, and test whether `--no-seccomp` is needed for Chromium. Fall back to remote CDP only if running Chromium inside the sandbox proves unreliable. If ai-jail adds `--setenv`/`--clearenv` support in the future, the ergonomic gap disappears.

## Sources

- ai-jail README — https://github.com/akitaonrails/ai-jail
- bubblewrap manpage — https://manpages.debian.org/testing/bubblewrap/bwrap.1.en.html
- Playwright Docker docs (seccomp profile) — https://playwright.dev/docs/docker
- Chromium Linux sandbox design — https://chromium.googlesource.com/chromium/src/+/0e94f26e8/docs/linux_suid_sandbox.md
- browser-tool — https://github.com/nuxion/browser-tool
