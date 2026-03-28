# Your Agent Needs a Harness, Not a Framework

Source: https://inngest.com/blog/your-agent-needs-a-harness-not-a-framework
Author: Dan Farrelly · 3/3/2026 · 13 min read

## Core Thesis

A **harness** connects, protects, and orchestrates components without doing the work itself. Every agent framework is rebuilding infrastructure that already exists: retry logic, state persistence, job queues, event routing. Durable, event-driven infrastructure IS the harness.

## Utah — Universally Triggered Agent Harness

Reference implementation: https://github.com/inngest/utah

A conversational agent (Telegram/Slack) with tools, memory, sub-agent delegation, and full durability. Minimal TypeScript, no framework — just Inngest functions, steps, and events around a think→act→observe loop.

"Universally triggered": webhooks, cron schedules, sub-agent invocations, inter-function events — the agent doesn't care how it was activated.

## Architecture

- Telegram/Slack webhooks hit Inngest Cloud
- Webhook transform converts payload to typed event
- Worker (local or remote) picks up event via `connect()` WebSocket API
- Agent loop runs, fires reply event
- Separate reply function handles channel-specific formatting

## Why Inngest over In-Process (OpenClaw)?

OpenClaw/Pi handle events and orchestration in-memory. Inngest decouples execution from orchestration, enabling:
- Step-level traces and observability
- Durable execution with retries
- Groundwork for distributed multi-player agent orchestration
- Event history as audit trail
- Built-in scheduling (crons, delayed functions)

## Six Functions, Not One Monolith

1. **handleMessage** — Main agent loop
2. **sendReply** — Channel-specific response formatting
3. **acknowledgeMessage** — Typing indicator (fires immediately)
4. **failureHandler** — Global error handler across all functions
5. **heartbeat** — Periodic scheduled check-ins
6. **subAgent** — Isolated sub-agent runs via step.invoke()

Each function has its own retry policy, concurrency controls, and trigger conditions.

## Key Implementation Details

### Singleton Concurrency
```typescript
singleton: { key: "event.data.sessionKey", mode: "cancel" }
```
One agent run per chat. New message cancels in-flight run and restarts with full context.

### Context Management (Learned the Hard Way)

Two-tier context pruning:
```typescript
const PRUNING = {
  keepLastAssistantTurns: 3,
  softTrim: { maxChars: 4000, headChars: 1500, tailChars: 1500 },
  hardClear: { threshold: 50_000, placeholder: "[Tool result cleared]" },
};
```

Plus:
- Session-level compaction (summarize history when tokens exceed threshold)
- Budget warnings (system messages when running low on iterations)
- Overflow recovery (force-compact on context-too-large errors)

### Tools
Uses pi-coding-agent tools: read, write, edit, bash, grep, find, ls
Custom tools: remember (daily log), web_fetch, delegate_task

### Multi-Provider LLM
Uses pi-ai abstraction. Switching providers is a config change:
```typescript
llm: {
  provider: "anthropic", // or "openai" or "google"
  model: "claude-sonnet-4-20250514",
}
```

## Key Insight: Harness vs Framework

The harness pattern means:
- LLM is the engine, tools are peripherals, memory is storage
- The harness (Inngest) connects them: retry, state, routing, observability
- No agent-to-agent protocol needed — just functions invoking functions
- Adding a new channel = webhook transform + reply function (agent loop unchanged)
