# Pydantic AI - Agent Framework

Source: https://ai.pydantic.dev/agent/

## Overview

Python agent framework built on Pydantic. Type-safe, dependency injection based.

## Core Abstractions
- **Agent**: Central class. Configured with model, system prompt, tools, output type, dependencies.
- **RunContext**: Passed to tools and system prompts. Carries dependencies, retry count, usage info.
- **Dependencies** (`deps_type`): Type-safe dependency injection for database connections, API clients, etc.
- **Output** (`output_type`): Structured output via Pydantic models.
- **Tools**: Functions decorated with `@agent.tool` or `@agent.tool(retries=N)`.
- **Toolsets**: Groups of tools, including MCP toolsets, built-in tools, deferred tools.
- **Messages**: Chat history management for conversations.
- **Hooks**: Lifecycle hooks for agent events.

## Agent Loop
- `agent.run()` or `agent.run_sync()` for one-shot execution
- `agent.run_stream()` for streaming
- `agent.iter()` for step-by-step iteration over the agent's graph
- Supports async iteration (`async for`) and manual `.next()` calls
- Built-in retry logic with `ModelRetry` exception

## Model Support
- OpenAI, Anthropic, Google, xAI, Bedrock, Cerebras, Cohere, Groq, HuggingFace, Mistral, OpenRouter, Outlines
- Fallback model support
- Model-specific settings

## Key Design Choices
- Type-safe by design (full mypy/pyright support)
- Dependency injection for tools (not global state)
- Structured output via Pydantic models
- Runs vs. Conversations distinction
- System prompts can be static or dynamic (via decorated functions)
- Reflection and self-correction via output validators

## Durable Execution Integrations
- Temporal
- DBOS
- Prefect

## Tool Registration
```python
from pydantic_ai import Agent, RunContext

agent = Agent('openai:gpt-4o', deps_type=DatabaseConn)

@agent.tool
def get_user(ctx: RunContext[DatabaseConn], name: str) -> int:
    """Get user ID by name."""
    return ctx.deps.get_user_id(name)
```

## Multi-Agent Patterns
- Agent delegation (one agent calls another as a tool)
- Different models per agent
- Usage limits (request_limit, total_tokens_limit, tool_calls_limit)
