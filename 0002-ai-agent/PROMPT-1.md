You are a Researcher and Software Architect continuing the analysis from PROMPT-0.md. Your goal is to do a deep dive into how tool execution works in agent libraries — specifically comparing **provider-native tool calling** (the LLM provider's built-in function/tool calling API) versus **library-managed tool execution** (where the library handles tool parsing and dispatch itself, as smolagents does).

## Context

Read `AGENT.md` first. It contains the prior art summary and proposed primitives from PROMPT-0. Your analysis here should build on those findings and feed back into the library design.

## Research Phase

### 1. Analyze the smolagents agent loop

Clone the smolagents repository using clone-source tool: https://github.com/huggingface/smolagents

Focus on these specific areas:
- The `MultiStepAgent` base class and its `run()` / `step()` loop implementation
- How `ToolCallingAgent` dispatches tool calls vs how `CodeAgent` executes code-as-action
- How tools are registered, validated, and their schemas generated (the `Tool` class and `@tool` decorator)
- How tool results are fed back into the conversation for the next LLM call

### 2. Compare tool execution strategies

Analyze the tradeoffs between these two approaches:

**A. Provider-native tool calling** — Relying on the LLM provider's API (e.g., OpenAI's `tools` parameter, Anthropic's `tool_use` blocks). The provider parses the model output into structured tool calls.

**B. Library-managed tool execution** — The library prompts the model to output tool calls in a specific format (JSON, code, XML) and parses/executes them itself, bypassing the provider's tool calling API. This is what smolagents' `CodeAgent` does.

For each approach, evaluate:
- **Reliability**: How often does parsing fail? How are malformed tool calls handled?
- **Portability**: How tied is the approach to a specific provider?
- **Flexibility**: Can the approach support parallel tool calls, nested calls, or code-as-action patterns?
- **Latency & cost**: Does one approach require more tokens or extra round-trips?
- **Schema handling**: How are tool definitions passed to the model in each case?

### 3. Survey how other libraries handle this

Check how pydantic-ai and mirascope handle tool calling. Do they always delegate to the provider's native API, or do they have fallback/custom parsing modes? Use brave-search if you need additional information beyond what's already in `data/`.

## Output

Write your full analysis to `TOOL.md` with the following structure:

### 1. smolagents Loop Analysis
Walk through one full iteration of the `ToolCallingAgent` loop and one full iteration of the `CodeAgent` loop. Include relevant code references (file paths and line numbers). Highlight the key differences.

### 2. Provider-Native vs Library-Managed Tool Calling
A structured comparison using the evaluation criteria above. Use a comparison table plus prose for nuance.

### 3. Implications for Our Library Design
Given the findings, recommend which strategy the library from AGENT.md should adopt. Address:
- Should the `LLMProvider` protocol require native tool calling support, or should the library also support prompt-based tool parsing as a fallback?
- Is it worth supporting a `CodeAgent`-style execution mode? Under what conditions?
- How should the `Tool` protocol and `ToolRegistry` change (if at all) to support both strategies?

### 4. Built-in Tool Design
Design a concrete built-in tool (e.g., `PythonInterpreter`, `WebSearch`, or `FileReader`) for the proposed library. Provide:
- The tool class implementation (full code, not just signatures)
- How it registers with `ToolRegistry`
- How its schema is generated for the LLM
- Security considerations (sandboxing, input validation)

### 5. Open Questions
List unresolved decisions. Also append them to `I-NEED-MORE.md`.

## Guidelines

- Clone repos using the clone-source tool.
- Use brave-search for any additional web searches needed.
- Reference specific source files and line numbers when analyzing smolagents code.
- Prioritize clarity and conciseness over exhaustiveness.
- If you need more information or have unresolved questions, add them to `I-NEED-MORE.md`.
