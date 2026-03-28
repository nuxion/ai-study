# Building Durable AI Agents: A Guide to Context Engineering

Source: https://inngest.com/blog/building-durable-agents
Author: Keoni Murray · 10/30/2025 · 11 min read

## Summary

Covers the 5 ways AI agents break in production and how to fix them using durable context management and workflow-level observability.

## The 5 Ways Agents Break

### 1. Agent's Memory Explodes Mid-Conversation
**Problem**: Dumping everything into context. At 32K tokens, most models drop below 50% of short-context baseline (GPT-4o falls from 99.3% to 69.7% accuracy).

**Fix**: Use vector database or external memory source. Query on-demand instead of cramming into prompt. Keep context lean, aim under 32K tokens.

Best practices:
- Vector DB for semantic recall (Pinecone, Weaviate)
- File system for large artifacts (S3, local storage)
- Estimate tokens and warn at 80% capacity

### 2. Agent Gives Different Answers to Same Question
**Problem**: Non-deterministic context assembly — retrieval order changes, timestamps shift, tool outputs vary.

**Fix**: Deterministic context assembly:
- Sort all retrieved data (by ID, timestamp, relevance score)
- Normalize schemas
- Set temperature=0 unless reasoning variance needed
- Snapshot assembled context before every model call for replay/debugging

### 3. Agent Loops Forever
**Problem**: Agent can't tell it's repeating itself. No loop detection or exit conditions. No visibility into reasoning chain.

**Fix**: Workflow-level observability with step replay:
- One step = one atomic operation
- Name steps descriptively
- Set max attempts per step
- Log decision rationale (confidence scores, thresholds)
- Always add exit conditions or max iteration count
- Use replay to reproduce exact failures

### 4. Agent Forgets What It's Doing (Context Drift)
**Problem**: Working memory doesn't persist between steps. State management is implicit.

**Fix**: Explicit state checkpointing:
- Store task goals in state
- Update state after each major step
- Pass state explicitly to each reasoning call
- Use structured state objects
- Version your state schema for migrations

### 5. Agent Crashes and Can't Recover
**Problem**: Agents built as all-or-nothing functions. No retry for partial failures.

**Fix**: Build recovery into workflow:
- Idempotent steps (safe to retry)
- Progress tracking (know what's done)
- Graceful degradation (partial results > nothing)
- Skip already-processed items on retry
- Test recovery logic explicitly

## Why Steps?

Steps turn invisible chaos into visible control:
- See where the agent got stuck, not just that it failed
- Replay from failed step instead of rerunning everything
- Measure cost, latency, and state across retries
- Evolve workflows safely, one step at a time
