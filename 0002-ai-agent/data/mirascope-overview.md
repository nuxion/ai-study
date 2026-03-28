# Mirascope - The LLM Anti-Framework

Source: https://mirascope.com/ + docs

## Philosophy
"Anti-framework" — minimal abstractions, uses standard Python patterns (decorators, classes). No lock-in to framework-specific primitives.

## Core Abstractions
- **`@llm.call(provider/model)`**: Decorator that turns a function into an LLM call. Returns a response object with `.text()`, `.tool_calls`, `.execute_tools()`, `.resume()`.
- **`@llm.tool`**: Decorator to define tools as plain functions with docstrings.
- **`@ops.version()`**: Automatic versioning, tracing, and cost tracking.
- **Structured outputs**: Via Pydantic models with `format=` parameter.

## Agent Loop Pattern
Mirascope doesn't impose an agent loop — you write it yourself:
```python
response = librarian("Recommend some sci-fi books")
while response.tool_calls:
    tool_outputs = response.execute_tools()
    response = response.resume(tool_outputs)
print(response.text())
```

## Tool Registration
```python
from mirascope import llm

@llm.tool
def get_available_books(genre: str) -> list[Book]:
    """Get available books in the library by genre."""
    return [Book(title="Dune", author="Frank Herbert")]

@llm.call("anthropic/claude-sonnet-4-5", tools=[get_available_books])
def librarian(request: str):
    return f"You are a librarian. {request}"
```

## Model Support
- OpenAI, Anthropic, Google, and others via provider string format ("provider/model")

## Key Design Choices
- No agent class — the loop is plain Python
- Response object carries `.tool_calls` and `.resume()` for continuing
- Tools are just decorated functions
- Observability via `@ops.version()` decorator (automatic tracing, cost tracking)
- Provider-agnostic via string-based model specification
- State management is manual (class-based agents with `self.messages`)

## Agent with State (class-based)
```python
class WebAssistant:
    messages: list = []

    async def _step(self, question: str):
        response = await self._stream(question)
        # process tools, append messages
        if tools_and_outputs:
            self.messages += response.tool_message_params(tools_and_outputs)
            await self._step("")  # continue loop

    async def run(self, question: str):
        await self._step(question)
```
