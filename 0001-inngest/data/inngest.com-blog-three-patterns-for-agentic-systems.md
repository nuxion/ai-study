# Three Sub-Agent Patterns You Need for Your Agentic System

Source: https://inngest.com/blog/three-patterns-you-need-for-agentic-systems
Author: Dan Farrelly · 3/11/2026 · 15 min read

## Summary

Every agentic system needs three delegation patterns: sync (block and wait), async (fire-and-forget), and scheduled (do it later). Sub-agents primarily serve context compression — the parent sees a summary instead of the full trajectory (90%+ token reduction).

## What a Sub-Agent Is

A separate LLM execution context spawned by a parent agent for a scoped task. Primary purpose: **context compression**. The sub-agent might read 8 files and make 15 tool calls. The parent sees a 750-token summary.

## Pattern 1: Sync — "Do this and wait"

Parent spawns sub-agent via `step.invoke()` and blocks until result comes back.

**When**: Parent needs the answer to continue (data lookups, analysis, code generation feeding into next step).

**Tradeoff**: Result enters parent's context window, but as a summary (90%+ reduction).

## Pattern 2: Async — "Go do this, report back"

Parent fires via `step.sendEvent()` and continues immediately. Sub-agent replies directly to user when finished.

**When**: Long-running research, report generation, analysis — anything that doesn't need a return value. **Default to this when unsure.**

**Tradeoff**: Parent can't incorporate the result in same turn. Each async sub-agent runs in total isolation.

## Pattern 3: Scheduled — "Do this later"

Same as async but with `ts` timestamp for delayed delivery.

**When**: Follow-ups, smart reminders, recurring checks.

**Key difference from cron**: "Remind me to check deploy metrics tomorrow at 9am" doesn't send a notification — it runs an agent at 9am that pulls live metrics and sends analysis. Context-aware at execution time.

## Decision Framework

- Need result to continue? → Sync
- Independent task, no blocking? → Async
- Multiple independent tasks? → Async (parallel)
- Specific future time? → Scheduled
- Not sure? → Default async (cheaper, keeps parent lean)

## Implementation

One reusable Inngest function handles all three modes. The difference is how it's triggered (invoke vs event vs delayed event) and where results go (parent vs user channel).

Two separate tools (delegate_task, delegate_async_task) instead of one tool with mode parameter — models are better at tool selection than parameter optimization.

Depth-1 delegation: sub-agents can't spawn sub-agents.

## Why Generic Beats Specialized

Arguments against premature agent specialization:
- **Tool overlap**: General purpose agents handle tools well
- **Routing paradox**: If router is smart enough to pick right agent, it could do the task
- **Wrong agent problem**: Subtle failures when wrong specialist partially succeeds
- **Eval surface explosion**: N agents need N eval suites + routing eval + O(N²) interaction tests

Anthropic's "Building Effective Agents" paper: "the most successful implementations weren't using complex frameworks or specialized libraries. Instead, they were building with simple, composable patterns."

### When specialization wins:
- Different model requirements (vision vs classification)
- Security boundaries
- Regulatory requirements
- Proven eval-driven evidence
