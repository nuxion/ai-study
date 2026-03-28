# Open Questions & Decisions Needed

## Architecture Decisions (Need User Input)

### 1. Async vs Sync First
Should the core API be async-first (`async def`) or sync-first with async wrappers?
- **Async-first**: More flexible, better for production (non-blocking I/O), but `asyncio.run()` boilerplate for scripts.
- **Sync-first**: Simpler for getting started, but requires wrapping for async apps.
- **Both** (like the `openai` SDK): Dual implementations. More maintenance but best DX.

### 2. Streaming Support
How should streaming be exposed?
- Separate method (`provider.chat_stream()`) — cleanest separation
- Parameter (`stream=True`) returning an iterator — fewer methods
- Not in v1 — simplest, add later

### 3. Concurrent Tool Execution
When the LLM returns multiple tool calls in one response:
- **Sequential** (simpler, safe default)
- **Concurrent** (faster, but tools may have ordering dependencies)
- **Configurable** per-agent (`concurrent_tools=True`)

### 4. Tool Error Handling Strategy
When a tool raises an exception:
- **Catch and return error as tool result** (lets LLM self-correct — Pydantic AI approach)
- **Propagate exception** (fail fast — simpler but loses self-correction)
- **Configurable** with catch as default

### 5. Dynamic System Prompts
Should system prompts support being callable (receiving context)?
```python
# Static
Agent(system_prompt="You are a helpful assistant.")
# Dynamic
Agent(system_prompt=lambda ctx: f"You are helping {ctx.user_name}.")
```

### 6. Target Use Cases for v1
Which use cases should drive v1 design?
- CLI tools / scripts (simple, synchronous)
- API backends (async, streaming)
- Long-running research agents (persistence, background jobs)
- All of the above?

## Research Gaps

### 7. Anthropic API Differences
The prompt says "take OpenAI API as reference." Anthropic's Messages API has structural differences (system prompt is a separate parameter, tool results are nested differently). How much should the `LLMProvider` abstract away vs. expose?

### 8. Token Counting
Accurate token counting requires model-specific tokenizers (tiktoken for OpenAI, etc.). Should the library:
- Ship with tiktoken as a dependency?
- Use a rough heuristic (chars / 4)?
- Let the provider implement `count_tokens()`?

### 9. Observability / Tracing
Mirascope has `@ops.version()`, Pydantic AI has Logfire integration, Hermes has built-in callbacks. What level of observability should v1 include?
- Just callbacks (minimal, flexible)
- OpenTelemetry spans
- Both
