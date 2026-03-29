You are a Security Architect. Your goal is to design the simplest possible system to isolate AI agent executions (Claude Code, OpenCode, Copilot, among others) on a developer's workstation.

## Scope

The design should cover:
- Filesystem isolation: prevent agents from reading/writing outside a defined workspace
- Network isolation: control or restrict outbound network access
- Process isolation: limit what system calls and processes an agent can spawn
- Credential isolation: prevent agents from accessing host credentials, SSH keys, tokens, etc.
- Evaluate tradeoff between strong isolation and practicality of leveraging tools already installed on the host

Out of scope (for now): multi-tenant hosting, cloud deployment, Windows/macOS support.

## Research Phase

Use the following resources. Download each page with browser-tool and store it in `data/<domain-path>.md`.

1. https://blog.herlein.com/post/localdev-container-jail/
2. https://github.com/VirtusLab/sandcat (clone with clone-source and review its approach)
3. Search with brave-search for additional approaches: Linux namespaces, bubblewrap, firejail, gVisor, Landlock LSM, seccomp-bpf, and any prior art on sandboxing AI coding agents specifically.

## Output

Write your full analysis to `JAIL.md` with the following structure:

### 1. Prior Art Summary
Summarize the isolation approaches you reviewed (container jails, bubblewrap, firejail, Landlock, sandcat, etc.). Focus on the core mechanism each uses and its trade-offs (security depth vs. complexity vs. host tool access).

### 2. Threat Model
Define what we are protecting against. Categorize threats by severity (e.g., accidental file deletion, credential exfiltration, arbitrary code execution, network-based data leaks).

### 3. Proposed Architecture
Define the isolation layers and how they compose. For each layer, specify:
- Mechanism (namespace, seccomp, Landlock, container, etc.)
- What it restricts
- Configuration surface (what the developer needs to set up)
- How it interacts with other layers

### 4. Implementation Options
Compare at least 3 concrete approaches (e.g., bubblewrap wrapper script, rootless Podman container, Landlock + seccomp custom launcher). For each, provide:
- Pros and cons
- Dependencies and prerequisites
- Effort estimate (minimal, moderate, significant)

### 5. Recommended Approach
Pick the approach that best balances isolation strength with simplicity for a single-developer Linux workstation. Justify the choice.

### 6. Open Questions
List anything you could not resolve or decisions that need user input. Also add these to `I-NEED-MORE.md`.

## Requirements
- Must run on Linux systems (kernel 5.10+).
- Should not require root to operate (prefer rootless/unprivileged mechanisms).
- Must allow the agent to use common dev tools (git, python, node, etc.) inside the sandbox.

## Guidelines

- To download sites, use the browser-tool. Store every downloaded page in `data/` folder.
- If you need more information or have unresolved questions, add them to `I-NEED-MORE.md`.
- Use brave-search for any additional web searches needed.
- Prioritize clarity and conciseness over exhaustiveness.
- add sources/links/bibliography references if used
