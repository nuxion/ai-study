You are a Researcher and Software Architect continuing the analysis from JAIL.md.

## Context

JAIL.md recommends two lightweight options for sandboxing AI agents on a Linux workstation:
- **Option A**: ai-jail (Rust binary wrapping bubblewrap + Landlock + seccomp)
- **Option B**: Custom bubblewrap wrapper script

This prompt investigates practical compatibility issues when running real dev tools inside these sandboxes.

## Research

### 1. Headless Browser Compatibility

[browser-tool](https://github.com/nuxion/browser-tool/) is a Node.js CLI that launches headless Chromium via Playwright. Chromium requires `/dev/shm`, certain syscalls (clone, futex, etc.), and optionally GPU access (`/dev/dri`).

For each option (ai-jail and custom bwrap script), determine:
- Can Chromium launch inside the sandbox without `--no-sandbox` (Chromium's own flag)?
- Which bwrap flags or ai-jail options are needed (e.g., `--dev /dev`, `/dev/shm` mount, seccomp exceptions)?
- Does `--no-gpu` or `--no-display` in ai-jail break headless Chromium?
- also evaluate the option of using remote debuging port to connect from the sandbox to an external browser
Clone https://github.com/nuxion/browser-tool/ with clone-source and review its dependencies.


### 2. Environment Variables

ai-jail inherits the parent shell's environment by default, but lockdown mode uses `--clearenv`. For each option, document:
- How to pass specific environment variables (e.g., `ANTHROPIC_API_KEY`, `NODE_EXTRA_CA_CERTS`) into the sandbox.
- How to prevent sensitive variables (e.g., `AWS_SECRET_ACCESS_KEY`) from leaking in.
- The bwrap flags (`--setenv`, `--unsetenv`) and ai-jail equivalents.

## Output

Write results to `SANDBOX-COMPAT.md` with:
- A section per topic (browser, env vars)
- Concrete bash examples using this project (`/home/nuxion/Projects/ai-study`) as the working directory
- A summary table of what works and what doesn't per option
- A table comparing each option based on the thread model described at JAIL.md
