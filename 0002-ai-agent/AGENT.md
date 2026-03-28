# Agent Library Design — Architecture & Primitives

## 1. Prior Art Summary

### Hermes Agent (NousResearch)
The most full-featured system reviewed. Core engine is `AIAgent` in `run_agent.py` — a synchronous orchestration loop responsible for prompt assembly, API-mode selection (OpenAI chat completions, Codex responses, Anthropic messages), tool execution (sequential or concurrent), session persistence (SQLite), compression, retries, and fallback models.

**Key abstractions**: AIAgent (loop controller), prompt builder, context compressor, prompt cacher, tool registry + toolsets, session storage (SQLite with lineage across compression splits), callback surfaces (tool_progress, thinking, reasoning, stream_delta, etc.), and a shared iteration budget across parent/subagents.

**Notable design decisions**: Tool execution is observable and interruptible. API calls can be cancelled mid-flight. Compression splits create new session IDs while preserving lineage. Budget pressure hints are injected near iteration limits.

### smolagents (HuggingFace)
Minimal library (~1000 LOC). Built around a single `MultiStepAgent` base class implementing ReAct (Reason + Act).

**Key abstractions**: `MultiStepAgent` (base), `CodeAgent` (actions as Python code) / `ToolCallingAgent` (actions as JSON), `Model` (LLM interface), `Tool` (via `@tool` decorator), step types (`SystemPromptStep`, `TaskStep`, `ActionStep`, `PlanningStep`), `ToolCollection`.

**Loop**: Initialize (system prompt + task) → while loop: write memory to messages → call model → parse action → execute → log `ActionStep` → run callbacks. Optional `PlanningStep` for periodic plan revision.

**Distinctive**: CodeAgent writes Python code as actions (enabling loops, conditionals, function nesting). Sandboxed execution via Modal, E2B, or Docker.

### Pydantic AI
Type-safe agent framework built on Pydantic. Heavier than smolagents but with stronger ergonomics for production use.

**Key abstractions**: `Agent` (central, configured with model/tools/output_type/deps), `RunContext` (carries dependencies, retry count, usage), dependency injection (`deps_type`), structured output via Pydantic models, `Toolsets`, `Hooks`, message history.

**Loop**: `agent.run()` (one-shot), `agent.run_stream()` (streaming), `agent.iter()` (step-by-step graph iteration with `async for` or manual `.next()`). Built-in retry logic with `ModelRetry` exception.

**Distinctive**: Type-safe dependency injection for tools (no global state). Output validators for self-correction. Durable execution integrations (Temporal, DBOS, Prefect). Multi-agent delegation where one agent calls another as a tool.

### Mirascope
Self-described "anti-framework" — minimal abstractions using standard Python patterns.

**Key abstractions**: `@llm.call(provider/model)` decorator turns functions into LLM calls. `@llm.tool` decorator for tool definitions. Response object carries `.tool_calls`, `.execute_tools()`, `.resume()`. `@ops.version()` for automatic tracing and cost tracking.

**Loop**: Explicitly written by the user — no agent class:
```python
response = my_function("query")
while response.tool_calls:
    tool_outputs = response.execute_tools()
    response = response.resume(tool_outputs)
```

**Distinctive**: No framework-imposed loop. State management is manual (class-based agents with `self.messages`). Provider-agnostic via string-based model specs (`"openai/gpt-4o"`, `"anthropic/claude-sonnet-4-5"`).

### Comparison Matrix

| Aspect | Hermes | smolagents | Pydantic AI | Mirascope |
|---|---|---|---|---|
| Loop control | Framework (AIAgent) | Framework (MultiStepAgent) | Framework (Agent.run/iter) | User code |
| Tool definition | Registry + toolsets | `@tool` decorator | `@agent.tool` decorator | `@llm.tool` decorator |
| State management | SQLite sessions | Memory → messages | Message history + deps | Manual (class attrs) |
| LLM providers | OpenAI, Anthropic, custom | HF, OpenAI, Anthropic, LiteLLM, local | 12+ providers | Provider string format |
| Type safety | Minimal | Minimal | Full (Pydantic) | Moderate (Pydantic) |
| Complexity | High (~production system) | Low (~1K LOC) | Medium | Low |
| Code-as-action | No | Yes (CodeAgent) | No | No |
| Durable execution | No (but compression/persistence) | No | Temporal, DBOS, Prefect | No |

---

## 2. Proposed Primitives

The library targets the sweet spot between Mirascope's explicitness and smolagents' structure: a clear set of composable primitives without an opinionated framework that hides the loop.

### `Tool` (Protocol)

**Responsibility**: Represents a callable capability the agent can invoke.

```python
from typing import Protocol, Any

class Tool(Protocol):
    name: str
    description: str
    parameters: dict[str, Any]  # JSON Schema

    def execute(self, **kwargs: Any) -> str:
        """Run the tool and return a string result."""
        ...
```

**Registration**: Via a `@tool` decorator that extracts name, docstring, and type hints into JSON Schema.

```python
@tool
def search_web(query: str) -> str:
    """Search the web for information."""
    ...
```

**Interaction**: Used by `Agent` via the `ToolRegistry`. Passed to the LLM as tool schemas.

### `ToolRegistry`

**Responsibility**: Stores and retrieves tools. Generates the tool schema list for LLM calls.

```python
class ToolRegistry:
    def register(self, tool: Tool) -> None: ...
    def get(self, name: str) -> Tool: ...
    def execute(self, name: str, **kwargs: Any) -> str: ...
    def schemas(self) -> list[dict]: ...  # OpenAI-compatible tool schemas
```

**Interaction**: Owned by `Agent`. Queried during prompt assembly and tool execution.

### `Message` (dataclass)

**Responsibility**: Represents a single message in the conversation history.

```python
from dataclasses import dataclass
from typing import Literal, Any

@dataclass
class Message:
    role: Literal["system", "user", "assistant", "tool"]
    content: str | None = None
    tool_calls: list[ToolCall] | None = None
    tool_call_id: str | None = None
    name: str | None = None

@dataclass
class ToolCall:
    id: str
    name: str
    arguments: dict[str, Any]
```

**Interaction**: Stored in `ConversationState`. Sent to `LLMProvider`.

### `ConversationState`

**Responsibility**: Manages the ordered list of messages and provides serialization.

```python
class ConversationState:
    messages: list[Message]

    def add(self, message: Message) -> None: ...
    def to_api_messages(self) -> list[dict]: ...  # OpenAI-format dicts
    def token_estimate(self) -> int: ...
    def trim(self, max_tokens: int) -> None: ...  # Drop oldest non-system messages
    def snapshot(self) -> dict: ...  # Serializable checkpoint
    @classmethod
    def from_snapshot(cls, data: dict) -> "ConversationState": ...
```

**Interaction**: Owned by `Agent`. Read by `LLMProvider` (via `to_api_messages()`). Mutated by the agent loop after each step.

### `LLMProvider` (Protocol)

**Responsibility**: Abstracts the LLM API call. Reference implementation targets OpenAI-compatible API.

```python
class LLMProvider(Protocol):
    def chat(
        self,
        messages: list[dict],
        tools: list[dict] | None = None,
        **kwargs: Any,
    ) -> LLMResponse: ...

@dataclass
class LLMResponse:
    content: str | None
    tool_calls: list[ToolCall] | None
    usage: TokenUsage | None
    raw: Any  # Original API response

@dataclass
class TokenUsage:
    prompt_tokens: int
    completion_tokens: int
    total_tokens: int
```

**Interaction**: Called by `Agent` in the loop. Receives messages + tool schemas, returns parsed response.

### `Agent`

**Responsibility**: Orchestrates the think → act → observe loop. The central coordinator.

```python
class Agent:
    def __init__(
        self,
        provider: LLMProvider,
        tools: list[Tool] | None = None,
        system_prompt: str | None = None,
        max_iterations: int = 10,
        callbacks: list[StepCallback] | None = None,
    ) -> None: ...

    def run(self, task: str) -> AgentResult: ...
    def step(self) -> StepResult: ...  # Single iteration (for manual control)

    # Internal
    state: ConversationState
    registry: ToolRegistry
```

```python
@dataclass
class StepResult:
    response: LLMResponse
    tool_results: list[ToolResult] | None
    is_final: bool

@dataclass
class AgentResult:
    output: str
    messages: list[Message]
    iterations: int
    total_usage: TokenUsage
```

**Interaction**: Uses `LLMProvider` for inference, `ToolRegistry` for tool execution, `ConversationState` for history. Reports progress via `StepCallback`.

### `StepCallback` (Protocol)

**Responsibility**: Hook for observing/intercepting each agent step.

```python
class StepCallback(Protocol):
    def on_step(self, step: StepResult, iteration: int) -> None: ...
```

**Interaction**: Called by `Agent` after each iteration. Used for logging, UI updates, budget enforcement, early stopping.

---

## 3. Agent Loop Design

### Pseudocode

```
agent.run(task):
    state.add(Message(role="system", content=system_prompt))
    state.add(Message(role="user", content=task))

    for iteration in range(max_iterations):
        # 1. THINK — call the LLM
        response = provider.chat(
            messages=state.to_api_messages(),
            tools=registry.schemas(),
        )

        # 2. Record assistant response
        state.add(Message(
            role="assistant",
            content=response.content,
            tool_calls=response.tool_calls,
        ))

        # 3. CHECK — is this a final response?
        if not response.tool_calls:
            return AgentResult(
                output=response.content,
                messages=state.messages,
                iterations=iteration + 1,
                total_usage=accumulated_usage,
            )

        # 4. ACT — execute each tool call
        for tc in response.tool_calls:
            result = registry.execute(tc.name, **tc.arguments)
            state.add(Message(
                role="tool",
                content=result,
                tool_call_id=tc.id,
            ))

        # 5. OBSERVE — run callbacks
        step = StepResult(response, tool_results, is_final=False)
        for cb in callbacks:
            cb.on_step(step, iteration)

        # 6. CONTEXT MANAGEMENT — trim if needed
        if state.token_estimate() > context_limit:
            state.trim(max_tokens=context_limit)

    # Budget exhausted
    raise MaxIterationsError(iteration=max_iterations)
```

### Sequence Diagram

```
User            Agent           LLMProvider      ToolRegistry
 |                |                  |                |
 |-- run(task) -->|                  |                |
 |                |-- chat() ------->|                |
 |                |<-- response -----|                |
 |                |                  |                |
 |                |  [if tool_calls]                  |
 |                |-- execute() -----|--------------->|
 |                |<-- result -------|----------------|
 |                |                  |                |
 |                |-- chat() ------->|  (next iter)   |
 |                |<-- response -----|                |
 |                |                  |                |
 |                |  [no tool_calls → final]          |
 |<-- result -----|                  |                |
```

### Manual Step Control

For users who want Mirascope-style explicit loops:

```python
agent = Agent(provider=my_provider, tools=[search_web])
agent.state.add(Message(role="user", content="Find info about X"))

while True:
    step = agent.step()
    print(f"Iteration: tool_calls={bool(step.tool_results)}")
    if step.is_final:
        print(step.response.content)
        break
```

---

## 4. State & Persistence

### In-Memory (Default)

`ConversationState` holds a `list[Message]` in memory. Sufficient for short-lived agents (CLI tools, single-request APIs, scripts). This is the default and requires zero configuration.

### Context Management

Two strategies, inspired by Inngest's Utah reference implementation findings:

1. **Soft trim**: When token estimate exceeds threshold, drop the content of old tool results (keep first/last N chars) while preserving message structure. This maintains the conversation skeleton.
2. **Hard trim**: When tokens exceed a hard limit, drop oldest non-system messages entirely.

```python
class ConversationState:
    def trim(self, max_tokens: int, strategy: Literal["soft", "hard"] = "soft") -> None: ...
```

### Serialization

`snapshot()` / `from_snapshot()` produce JSON-serializable dicts. This enables:
- Saving/loading agent state to disk (JSON files)
- Storing checkpoints in a database
- Resuming interrupted agents

```python
# Save
data = agent.state.snapshot()
Path("checkpoint.json").write_text(json.dumps(data))

# Resume
data = json.loads(Path("checkpoint.json").read_text())
agent.state = ConversationState.from_snapshot(data)
```

### Is a Task Queue Justified?

Based on the 0001-inngest findings:

**For this library's scope: No.** A task queue (Celery, Inngest, etc.) is not justified as a built-in dependency. Reasons:

1. **Scope mismatch**: This library targets a single-agent tool-calling loop. The overhead of a broker (Redis/RabbitMQ) and workers is disproportionate to the problem.
2. **Step-level durability is the real value** of Inngest/Temporal, but implementing it requires deep integration with the execution model (memoized steps, replay semantics). This is a fundamentally different architecture, not something you bolt onto a simple loop.
3. **The 0001-inngest analysis showed** that Celery lacks step-level memoization, making it a poor fit for agent loops where you don't want to re-execute expensive LLM calls. You'd end up building half of Inngest on top of Celery.
4. **The checkpoint/snapshot approach covers the 80% case**: save state after each step, resume from last checkpoint on failure. Not as elegant as Inngest's transparent memoization, but sufficient and zero-dependency.

**Recommendation**: Design the `ConversationState.snapshot()` / `from_snapshot()` API to be integration-friendly so users *can* plug in Celery, Temporal, or Inngest at the application level if they need it. The library shouldn't impose a queue but shouldn't prevent one either.

**When a queue/durable execution makes sense** (future scope):
- Multi-tenant production systems with concurrency control
- Agent runs that span minutes/hours (research agents, data pipelines)
- When you need observability, replay, and cancellation at the infrastructure level
- When running on serverless platforms where functions have execution time limits

### Background Jobs (Optional Extension)

For long-running tasks, the snapshot/resume design enables a simple pattern:

```python
# Application-level background execution (not library-level)
import threading

def run_agent_background(agent, task, on_complete):
    def _run():
        result = agent.run(task)
        on_complete(result)
    thread = threading.Thread(target=_run, daemon=True)
    thread.start()
    return thread
```

For production background jobs, users should integrate with their existing job infrastructure (Celery, RQ, Dramatiq, or cloud-native solutions). The library provides the primitives (`snapshot`/`from_snapshot`) to make this straightforward.

---

## 5. Open Questions

1. **Async support**: Should the `Agent` and `LLMProvider` be async-first (`async def chat(...)`) or sync-first with async wrappers? Most LLM SDKs (openai, anthropic) offer both. Async-first is more flexible but adds complexity for simple use cases.

2. **Streaming**: Should `LLMProvider.chat()` support streaming responses? This matters for interactive UIs. Options: separate `chat_stream()` method, or a `stream=True` parameter returning an iterator.

3. **Concurrent tool execution**: When the LLM returns multiple tool calls, should they execute in parallel by default (like Hermes) or sequentially? Parallel is faster but some tools may have ordering dependencies.

4. **Tool output format**: Should tool results always be strings, or support structured data (dicts, Pydantic models) that get serialized? String-only is simpler but forces tools to handle their own serialization.

5. **Error handling in tools**: When a tool raises an exception, should the library catch it and return the error as a tool result (so the LLM can self-correct), or propagate it? Most frameworks (Pydantic AI, smolagents) catch and let the LLM retry.

6. **System prompt mutability**: Should the system prompt be dynamic (callable that receives context, like Pydantic AI's `@agent.system_prompt`) or static? Dynamic enables context-aware instructions but adds complexity.

7. **Maximum context handling**: When context exceeds the model's window, should the library automatically compress/summarize (like Hermes) or just trim? Summarization requires an extra LLM call; trimming is cheaper but loses information.

8. **OpenAI API as reference**: The prompt specifies OpenAI API as reference. Should the `LLMProvider` interface strictly mirror OpenAI's chat completions API shape, or abstract it further? Strict mirroring makes the OpenAI implementation trivial but may not fit other providers cleanly.
