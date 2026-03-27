# How to Build a Durable AI Agent with Inngest

Source: https://inngest.com/blog/ai-agents-inngest-durable-steps

Author: Dan Farrelly · 3/17/2026 · 13 min read

## Summary

Use Inngest's step primitives to build resilient, observable AI agents without a heavyweight framework.

Most AI agent tutorials stop at the happy path — call the LLM, run a tool, loop. But in production: tool calls fail, LLM providers rate-limit you, long-running tasks time out, and you can't see what happened when something goes wrong.

## Three Primitives — All You Need

Any AI agent is really just a series of steps. An LLM call is a step. A tool execution is a step. Saving data is a step. Inngest makes each step durable — tracked, retryable, and resumable if something crashes.

1. **`step.run()`** — Execute a unit of work durably. Use it for LLM calls, tool execution, saving data. Each `step.run()` is memoized: if the function resumes after a failure, completed steps return their cached results instantly.

2. **`step.invoke()`** — Call another Inngest function and wait for its result. This is how you delegate work to a sub-agent synchronously. The parent function pauses (no compute burned) until the child finishes and returns.

3. **`step.sendEvent()`** — Emit an event that triggers other Inngest functions. Fire-and-forget: the current function keeps going, and the triggered function runs independently.

## Setting Up

```
npm install inngest
```

Initialize a client:
```typescript
import { Inngest } from "inngest";
export const inngest = new Inngest({ id: "ai-agent" });
```

Dev server:
```
npx inngest-cli@latest dev
```

Serve functions over HTTP (Next.js example):
```typescript
// app/api/inngest/route.ts
import { serve } from "inngest/next";
import { inngest } from "@/inngest/client";
import { handleMessage } from "@/inngest/functions";

export const { GET, POST, PUT } = serve({
  client: inngest,
  functions: [handleMessage],
});
```

## The Agent Loop

Every agent is a loop: Think → Act → Observe → Repeat.

Steps:
1. **Load context** — Build the system prompt.
2. **Load history (Optional)** — Pre-load recent conversation history.
3. **Add the user message**
4. **The loop**:
   - Think: Call the LLM itself.
   - Execute tools: Call the tool and append to the messages array.
5. **Handle result** — Reply to the user, save the result, etc.

```typescript
export function createAgentLoop(userMessage: string, sessionKey: string) {
  return async (step: StepAPI, logger: Logger) => {
    const systemPrompt = await step.run("load-context", async () => {
      return await buildSystemPrompt();
    });

    let history = await step.run("load-history", async () => {
      return await buildConversationHistory(sessionKey);
    });

    const messages: Message[] = [
      ...history.map(toMessage),
      { role: "user", content: userMessage, timestamp: Date.now() },
    ];

    let iterations = 0;
    let done = false;
    let finalResponse = "";

    while (!done && iterations < config.loop.maxIterations) {
      iterations++;

      const llmResponse = await step.run("think", async () => {
        return await callLLM(systemPrompt, messages, tools);
      });

      const toolCalls = llmResponse.toolCalls;

      if (toolCalls.length > 0) {
        messages.push(llmResponse.message);
        for (const tc of toolCalls) {
          const toolResult = await step.run(`tool-${tc.name}`, async () => {
            return await executeTool(tc.id, tc.name, tc.arguments);
          });
          messages.push({
            role: "toolResult",
            toolCallId: tc.id,
            toolName: tc.name,
            content: [{ type: "text", text: toolResult.result }],
            isError: toolResult.error || false,
          });
        }
      } else if (llmResponse.text) {
        finalResponse = llmResponse.text;
        done = true;
      }
    }

    return { response: finalResponse, iterations };
  };
}
```

Key insight: Every LLM call is `step.run("think", ...)`. Every tool execution is `step.run("tool-{name}", ...)`. If the function crashes mid-loop (say iteration 7 after 4 tool calls), it resumes from the last completed step, not the beginning.

## The Main Function

```typescript
export const handleMessage = inngest.createFunction(
  {
    id: "agent-handle-message",
    retries: 2,
    triggers: [agentMessageReceived],
    singleton: { key: "event.data.sessionKey", mode: "cancel" },
  },
  async ({ event, step, logger }) => {
    const { message, sessionKey } = event.data;

    await step.run("save-incoming", async () => {
      await appendToSession(sessionKey, "user", message);
    });

    const agentLoop = createAgentLoop(message, sessionKey);
    const result = await agentLoop(step, logger);

    await step.run("save-response", async () => {
      await appendToSession(sessionKey, "assistant", result.response);
    });

    await step.run("reply", async () => {
      return await sendReplyToChannel(result.response, sessionKey);
    });

    return result;
  },
);
```

- **`singleton`** ensures only one run per session at a time. New messages cancel in-flight runs.
- **`retries: 2`** retries the entire function on failure, combined with step-level durability.

## Tool Calls in Steps

Each tool call runs inside its own step:
- Independently retryable (a bash timeout retries just that step, not the entire loop).
- Memoized (if function restarts, completed tools return cached results).
- Traced (each tool invocation is visible in the dashboard).

## Observability: Traces for Free

With step-based execution, you get detailed traces with no extra instrumentation:
- Every step in sequence
- Input and output for each step
- Timing per step
- Token usage and costs per iteration

Extended traces middleware uses OpenTelemetry:
```typescript
import { extendedTracesMiddleware } from "inngest/experimental";

export const inngest = new Inngest({
  id: "ai-agent",
  middleware: [extendedTracesMiddleware()],
});
```

## Sub-Agents: Delegating Work

A sub-agent is just another Inngest function with its own agent loop. The parent uses `step.invoke()` to call it.

```typescript
if (tc.name === "delegate_task") {
  const subResult = await step.invoke("sub-agent", {
    function: subAgent,
    data: {
      task: tc.arguments.task as string,
      subSessionKey,
      parentSessionKey: sessionKey,
    },
  });
}
```

Three patterns:
- **Synchronous**: `step.invoke()` — blocks until sub-agent finishes.
- **Asynchronous**: `step.sendEvent()` — fire-and-forget.
- **Scheduled**: `step.sendEvent()` with `ts` timestamp — future execution.

## Key Primitives Summary

| Pattern | Inngest Primitive | Use Case |
|---------|------------------|----------|
| Durable steps | `step.run()` | Each LLM call and tool execution |
| Sync sub-agent | `step.invoke()` | Blocking delegation |
| Async sub-agent | `step.sendEvent()` | Fire-and-forget |
| Scheduled sub-agent | `step.sendEvent()` + `ts` | Future execution |
| Singleton | `singleton` config | One run per session |
| Observability | `extendedTracesMiddleware` | Full step-level traces |

Reference repo: https://github.com/inngest/utah
