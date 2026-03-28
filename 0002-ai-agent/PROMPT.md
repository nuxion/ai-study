You are a Researcher and Software Architect. Your goal is to design the core primitives and architecture for a minimal Python agent library that implements a tool-calling agent loop.

## Scope

The library should support:
- A single-agent loop (receive task → think → select tool → execute → observe → repeat)
- Tool registration and execution
- Conversation/state management across loop iterations
- LLM-provider agnostic design (but take openai API as reference)
- Optional: durable execution / retry semantics for long-running agents
- Optional: Background jobs, long-running task that can be execute in the background 

Out of scope (for now): multi-agent orchestration, GUI, RAG pipelines.

## Research Phase

Use the following resources. Download each page with browser-tool and store it in `data/<domain-path>.md`.

1. https://hermes-agent.nousresearch.com/docs/developer-guide/architecture/
2. https://hermes-agent.nousresearch.com/docs/developer-guide/agent-loop/
3. If those URLs fail or lack detail, search for comparable open-source Python agent libraries (e.g. smolagents, pydantic-ai, mirascope, or similar) using brave-search and download their architecture docs instead.

Additionally, read the analysis in `0001-inngest/INNGEST.md` and `0001-inngest/CELERY.md`. Extract whether a task queue (Celery, Inngest, or similar) adds value for durable agent execution, or whether it is unnecessary overhead for the scope defined above.

## Output

Write your full analysis to `AGENT.md` with the following structure:

### 1. Prior Art Summary
Summarize the architectures you reviewed (Hermes Agent, and any others found). Focus on the core abstractions each uses (agent, tool, memory, loop controller, etc.).

### 2. Proposed Primitives
Define each primitive (Python class or protocol) the library needs. For each, specify:
- Name and responsibility
- Key attributes and methods (signatures, not full implementations)
- How it interacts with other primitives

### 3. Agent Loop Design
Describe the agent loop step-by-step. Include a sequence diagram or pseudocode showing one full iteration.

### 4. State & Persistence
How is conversation history and tool state managed? Address: in-memory vs. persistent, serialization format, and whether a task queue is justified (reference your 0001-inngest findings here).

### 5. Open Questions
List anything you could not resolve or decisions that need user input. Also add these to `I-NEED-MORE.md`.

## Guidelines

- To download sites, use the browser-tool. Store every downloaded page in `data/` folder.
- If you need more information or have unresolved questions, add them to `I-NEED-MORE.md`.
- Use brave-search for any additional web searches needed.
- Prioritize clarity and conciseness over exhaustiveness.

