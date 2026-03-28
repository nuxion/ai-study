# Hermes Agent - Agent Loop Internals

Source: https://hermes-agent.nousresearch.com/docs/developer-guide/agent-loop/

## Core responsibilities

`AIAgent` is responsible for:
- Assembling the effective prompt and tool schemas
- Selecting the correct provider/API mode
- Making interruptible model calls
- Executing tool calls (sequentially or concurrently)
- Maintaining session history
- Handling compression, retries, and fallback models

## API modes

| API mode | Used for |
|----------|----------|
| `chat_completions` | OpenAI-compatible chat endpoints, including OpenRouter and most custom endpoints |
| `codex_responses` | OpenAI Codex / Responses API path |
| `anthropic_messages` | Native Anthropic Messages API |

The mode is resolved from explicit args, provider selection, and base URL heuristics.

## Turn lifecycle

```
run_conversation()
  -> generate effective task_id
  -> append current user message
  -> load or build cached system prompt
  -> maybe preflight-compress
  -> build api_messages
  -> inject ephemeral prompt layers
  -> apply prompt caching if appropriate
  -> make interruptible API call
  -> if tool calls: execute them, append tool results, loop
  -> if final text: persist, cleanup, return response
```

## Tool execution modes

- Sequential execution for single or interactive tools
- Concurrent execution for multiple non-interactive tools
- Preserves message/result ordering when reinserting tool responses into conversation history

## Callback surfaces

Supports platform/integration callbacks:
- `tool_progress_callback`
- `thinking_callback`
- `reasoning_callback`
- `clarify_callback`
- `step_callback`
- `stream_delta_callback`
- `tool_gen_callback`
- `status_callback`

These are how CLI, gateway, and ACP integrations stream intermediate progress and interactive approval/clarification flows.

## Budget and fallback behavior

Tracks a shared iteration budget across parent and subagents. Injects budget pressure hints near the end of the available iteration window. Fallback model support allows switching providers/models when the primary route fails.

## Compression and persistence

During long runs, Hermes may:
- Flush memory before context loss
- Compress middle conversation turns
- Split the session lineage into a new session ID after compression
- Preserve recent context and structural tool-call/result consistency
