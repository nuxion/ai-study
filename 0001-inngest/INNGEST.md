# Inngest: Analysis & Summary

## What Inngest Proposes

Inngest is a **durable execution platform** — not just a message queue, but a full orchestration layer that makes any code reliable by default. It sits between your application and the chaos of distributed systems.

### Core Concept: Durable Steps

The fundamental abstraction is the **step**. Any unit of work (an LLM call, a database write, an API request) wrapped in `step.run()` becomes:

- **Memoized**: If the function restarts (crash, deployment, scaling), completed steps return cached results instantly — no re-execution.
- **Retryable**: Failed steps are retried independently, not the entire workflow.
- **Traceable**: Each step appears in a dashboard with inputs, outputs, and timing.

This means you write normal code (functions, loops, conditionals) and Inngest handles the failure modes that usually require queues, state machines, and custom retry logic.

### What You Get

| Capability | How Inngest Does It |
|---|---|
| Background jobs | Functions triggered by events |
| Cron / scheduled work | Cron expression as a trigger |
| Multi-step workflows | `step.run()` chains within a function |
| Sub-task delegation | `step.invoke()` (sync) or `step.sendEvent()` (async) |
| Flow control | Declarative throttling, concurrency, priority, debounce, batching |
| Multi-tenancy | Concurrency keys per account/user |
| Observability | Built-in traces, metrics, and alerting — no instrumentation needed |
| Recovery | Replay failed runs in bulk, bulk cancellation |
| AI agent loops | Steps make think→act→observe loops durable and observable |

### Architecture Model

- **Event-driven**: Functions are triggered by events (webhooks, API calls, schedules, other functions).
- **Infraless**: No queues, workers, or brokers to manage. You deploy your code to any platform (Vercel, AWS, GCP, etc.) and Inngest orchestrates execution.
- **Language-agnostic**: SDKs for TypeScript, Python, Go, and Kotlin.
- **Runs in your infra**: Inngest calls your functions via HTTP; your code runs on your servers/serverless, not on Inngest's infrastructure.

### The AI Agent Angle

Inngest has positioned itself strongly for AI agent workflows. The step primitives map naturally to agent loops:
- `step.run("think")` → LLM call (memoized, retryable)
- `step.run("tool-X")` → tool execution (independent retry, cached)
- `step.invoke("sub-agent")` → delegate to a child agent (parent pauses, no compute wasted)
- `step.sendEvent()` → fire-and-forget async work

This gives you durability (crash mid-loop? resume from last step), observability (see every LLM call and tool result in traces), and cost savings (no re-executing expensive LLM calls on retry).

#### AgentKit

AgentKit is their dedicated framework for building AI agents on top of Inngest:
```javascript
const writer = new Agent({
  name: "writer",
  system: "You are an expert writer.",
  model: openai({ model: "gpt-4o", step }),
});
const network = new Network({
  agents: [writer],
  defaultModel: openai({ model: "gpt-4o", step }),
});
```
Docs: https://agentkit.inngest.com/

#### step.ai APIs
- **`step.ai.wrap`**: Wrap any AI SDK call (Vercel AI, etc.) to gain observability, metrics, and monitoring automatically.
- **`step.ai.infer`**: Offload inference requests via Inngest's infrastructure, reducing serverless compute costs while gaining telemetry.

#### Three Sub-Agent Patterns

Sub-agents primarily serve **context compression** — 90%+ token reduction. The parent sees a summary, not the full trajectory of tool calls.

| Pattern | Primitive | When to Use |
|---|---|---|
| **Sync** — "Do this and wait" | `step.invoke()` | Parent needs the result to continue |
| **Async** — "Fire and forget" | `step.sendEvent()` | Long-running research, reports; default when unsure |
| **Scheduled** — "Do this later" | `step.sendEvent()` + `ts` | Future follow-ups, smart reminders with live data |

Key insight: scheduled sub-agents differ from cron — they run an agent at execution time with live data, not a pre-composed message. "Remind me to check deploy metrics tomorrow" runs an agent that actually pulls metrics at that time.

### Philosophy: Harness, Not Framework

Inngest's blog argues that agent runtimes need a **harness** (the infrastructure layer that connects, protects, and orchestrates), not a framework. Every agent framework rebuilds retry logic, state persistence, job queues, and event routing from scratch. Durable, event-driven infrastructure already solves these problems.

Reference implementation: **Utah** (https://github.com/inngest/utah) — a conversational agent (Telegram/Slack) built with 6 small Inngest functions connected by events, no framework.

Key architectural decisions from Utah:
- **Singleton concurrency**: One agent run per chat; new message cancels in-flight run.
- **Two-tier context pruning**: Soft-trim old tool results (keep head+tail), hard-clear at 50K chars.
- **Session compaction**: Summarize conversation history when tokens exceed threshold.
- **Generic over specialized**: Avoid premature agent specialization — the routing layer becomes more complex than the agents themselves. Specialize only when evals prove necessity.

### The 5 Ways Agents Break in Production

From Inngest's context engineering guide:
1. **Memory explosion**: Models degrade at 32K+ tokens (GPT-4o drops from 99.3% to 69.7% accuracy). Fix: vector DB for on-demand recall, not context stuffing.
2. **Non-deterministic answers**: Retrieval order changes cause different reasoning. Fix: sort all data deterministically, normalize schemas, snapshot context for replay.
3. **Infinite loops**: No loop detection or visibility. Fix: observable steps with max iterations and exit conditions.
4. **Context drift**: Agent forgets its goal mid-execution. Fix: explicit state checkpointing after each major step.
5. **Unrecoverable crashes**: All-or-nothing execution. Fix: idempotent steps with progress tracking and durable execution.

### Pricing

| Plan | Price | Executions Included |
|---|---|---|
| Hobby | $0/mo | 50K/mo, 5 concurrent steps, 24h traces |
| Pro | From $75/mo | 1M/mo, 100+ concurrent steps, 7-day traces |
| Enterprise | Contact | Custom, 500-50K concurrent, 90-day traces, SAML/RBAC |

Volume pricing: $0.00005/execution at 1-5M, dropping to $0.000015 at 50-100M. First 50K/mo always free.

Execution = each run or step. Formula: (runs × steps per run) + runs = total executions.

---

## Alternatives

### 1. Cloud Provider Managed Services

#### AWS Step Functions + SQS/EventBridge
- **Step Functions** provides state-machine-based workflow orchestration with visual designer.
- **SQS** handles queueing; **EventBridge** handles event routing.
- **Pros**: Deep AWS integration, pay-per-use, mature.
- **Cons**: State machines are JSON-based (ASL), not code. Verbose for complex logic. No built-in multi-tenant flow control. Observability requires CloudWatch + X-Ray setup. Steep learning curve for non-trivial workflows.

#### Google Cloud Workflows + Cloud Tasks/Pub/Sub
- **Cloud Workflows** defines workflows in YAML/JSON.
- **Cloud Tasks** for task queues; **Pub/Sub** for event-driven patterns.
- **Pros**: Serverless, GCP-native.
- **Cons**: YAML-based workflow definition is awkward for complex logic. Less mature than AWS Step Functions. Limited flow control primitives.

#### Azure Durable Functions
- **Closest to Inngest's model**. Code-first orchestration with durable state.
- Supports fan-out/fan-in, human interaction, chaining.
- **Pros**: Workflows are real code (C#, JavaScript, Python). Automatic checkpointing and replay.
- **Cons**: Azure lock-in. Less polished DX than Inngest. No built-in multi-tenant flow control, throttling, or priority. Observability requires Application Insights setup.

### 2. Self-Hosted / Open Source

#### Temporal
- The most direct competitor. Durable execution with code-first workflows.
- **Pros**: Battle-tested at scale (Uber, Netflix). Multi-language SDKs (Go, Java, Python, TS, PHP). Strong durability guarantees. Open source with cloud offering. Built-in UI for workflow inspection.
- **Cons**: Significant operational burden to self-host (requires Cassandra/MySQL + Elasticsearch). Complex mental model (activities, workflows, workers, task queues). Code is proxied through Temporal's library, altering the runtime — debugging is harder because code doesn't run natively. Requires 3 files (activities + workflow + worker) vs Inngest's 2 (workflow + server). Manual workflow versioning (error-prone). Recovery tools are manual/custom. Weeks to production vs minutes for Inngest.
- **Key DX difference**: Temporal uses `proxyActivities` to intercept function calls at runtime; Inngest uses native `step.run()` wrappers that execute directly. This makes Inngest code easier to debug and test locally.

#### Celery (Python)
- Traditional distributed task queue built on message brokers (Redis, RabbitMQ).
- **Pros**: Mature Python ecosystem. Well-understood. Canvas primitives (chains, groups, chords) for workflow patterns.
- **Cons**: No durable execution / step memoization. No built-in multi-tenant flow control. Limited observability (requires Flower or custom setup). Error recovery is manual (dead-letter queues, custom retry logic). See CELERY.md for deeper comparison.

#### BullMQ (Node.js)
- Redis-based queue for Node.js.
- **Pros**: Good for simple background jobs. Flow support for parent-child jobs.
- **Cons**: Redis-dependent. No step-level durability. Limited flow control compared to Inngest.

### 3. Comparison Summary

| Feature | Inngest | AWS Step Functions | Temporal | Celery |
|---|---|---|---|---|
| Workflow definition | Code (steps) | JSON (ASL) | Code (activities) | Code (tasks) |
| Durable steps / memoization | Yes | Yes (state machine) | Yes | No |
| Built-in flow control | Throttle, concurrency, priority, debounce, batch | Limited | Rate limiting | Rate limiting only |
| Multi-tenant fairness | Yes (concurrency keys) | No | No (manual) | No |
| Observability | Built-in traces & metrics | CloudWatch/X-Ray | Built-in UI | Flower (separate) |
| Infra to manage | None (SaaS) or self-host | None (AWS managed) | Cassandra/MySQL + ES | Redis/RabbitMQ |
| AI agent support | First-class (AgentKit) | Not specific | Not specific | Not specific |
| Language support | TS, Python, Go, Kotlin | Any (via Lambda) | Go, Java, Python, TS, PHP | Python |
| Replay / recovery | Built-in bulk replay | Re-execute from state | Built-in | Manual (DLQ) |
| Code style | Native step wrappers | JSON state machine | Proxied activities | Native tasks |
| Workflow versioning | Automatic | N/A | Manual (error-prone) | N/A |
| Time to production | Minutes | Hours | Weeks | Days |
