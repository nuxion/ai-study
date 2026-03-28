# Hermes Agent - Architecture

Source: https://hermes-agent.nousresearch.com/docs/developer-guide/architecture/

## High-level structure

```
hermes-agent/
├── run_agent.py              # AIAgent core loop
├── cli.py                    # interactive terminal UI
├── model_tools.py            # tool discovery/orchestration
├── toolsets.py               # tool groupings and presets
├── hermes_state.py           # SQLite session/state database
├── batch_runner.py           # batch trajectory generation
│
├── agent/                    # prompt building, compression, caching, metadata, trajectories
├── hermes_cli/               # command entrypoints, auth, setup, models, config, doctor
├── tools/                    # tool implementations and terminal environments
├── gateway/                  # messaging gateway, session routing, delivery, pairing, hooks
├── cron/                     # scheduled job storage and scheduler
├── honcho_integration/       # Honcho memory integration
├── acp_adapter/              # ACP editor integration server
├── acp_registry/             # ACP registry manifest + icon
├── environments/             # Hermes RL / benchmark environment framework
├── skills/                   # bundled skills
├── optional-skills/          # official optional skills
└── tests/                    # test suite
```

## Major subsystems

### Agent loop
The core synchronous orchestration engine is `AIAgent` in `run_agent.py`.
Responsible for: provider/API-mode selection, prompt construction, tool execution, retries and fallback, callbacks, compression and persistence.

### Prompt system
Prompt-building logic split between: `run_agent.py`, `agent/prompt_builder.py`, `agent/prompt_caching.py`, `agent/context_compressor.py`.

### Provider/runtime resolution
Shared runtime provider resolver used by CLI, gateway, cron, ACP, and auxiliary calls.

### Tooling runtime
Tool registry, toolsets, terminal backends, process manager, and dispatch rules.

### Session persistence
Historical session state stored primarily in SQLite, with lineage preserved across compression splits.

### Messaging gateway
Long-running orchestration layer for platform adapters, session routing, pairing, delivery, and cron ticking.

### ACP integration
Exposes Hermes as an editor-native agent over stdio/JSON-RPC.

### Cron
Cron jobs implemented as first-class agent tasks, not just shell tasks.

### RL / environments / trajectories
Full environment framework for evaluation, RL integration, and SFT data generation.

## Design themes
- Prompt stability matters
- Tool execution must be observable and interruptible
- Session persistence must survive long-running use
- Platform frontends should share one agent core
- Optional subsystems should remain loosely coupled where possible
