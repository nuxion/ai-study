# smolagents - HuggingFace Agent Framework

Source: https://huggingface.co/docs/smolagents/en/index + conceptual guide

## What is smolagents?

Open-source Python library for building agents in a few lines of code. Logic fits in ~1000 lines.

## Key Features
- **CodeAgent**: Writes actions as Python code (function nesting, loops, conditionals). Secure execution via sandboxed environments (Modal, E2B, Docker).
- **ToolCallingAgent**: JSON/text-based tool-calling (standard approach).
- Both inherit from `MultiStepAgent` (ReAct framework abstraction).
- **Model-agnostic**: HF Inference, OpenAI, Anthropic, LiteLLM, local Transformers, Ollama.
- **Tool-agnostic**: MCP servers, LangChain tools, HF Spaces as tools.
- **Hub integrations**: Share/load agents and tools to/from HF Hub as Gradio Spaces.

## Architecture: Multi-step Agent Loop (ReAct)

Based on Yao et al., 2022 — "Reason" + "Act" cycle.

### Loop Steps:
1. **Initialization**: System prompt → `SystemPromptStep`, user query → `TaskStep`
2. **While loop (ReAct)**:
   - `agent.write_memory_to_messages()` → converts agent logs to LLM-readable chat messages
   - Send messages to `Model` object → get completion
   - Parse completion to get action (JSON blob for ToolCallingAgent, code snippet for CodeAgent)
   - Execute action → log result as `ActionStep`
   - Run all callback functions in `agent.step_callbacks`
3. **Optional planning**: Periodically revise plan → `PlanningStep` (includes facts about task)

## Core Abstractions
- `MultiStepAgent` (base class)
- `CodeAgent` / `ToolCallingAgent` (two agent types)
- `Model` (LLM interface)
- `Tool` (tool interface — `@tool` decorator)
- Step types: `SystemPromptStep`, `TaskStep`, `ActionStep`, `PlanningStep`
- `ToolCollection` (for MCP, LangChain, Spaces)

## Tool Registration
```python
from smolagents import CodeAgent, InferenceClientModel, tool

@tool
def get_weather(city: str) -> str:
    """Get the weather for a city."""
    return f"Sunny in {city}"

agent = CodeAgent(tools=[get_weather], model=InferenceClientModel())
result = agent.run("What's the weather in Paris?")
```
