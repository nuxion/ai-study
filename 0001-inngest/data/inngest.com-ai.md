# Ship AI workflows and Agents to production faster

Source: https://inngest.com/ai

## AI-Specific Features

### Use Cases Supported
RAG, Multi-model chains, Embedding pipelines, GraphRAG, Tree of Thoughts, Tool use, Prompt chaining, Guardrails, Observability, Scoring

### Key Capabilities for AI

1. **Reliable orchestration**: Handle workflows across multiple models, external tools, and data sources with full observability and retries.

2. **Efficient resource management**: Use `step.ai.infer` to proxy long-running LLM requests, reducing serverless compute costs while gaining enhanced telemetry.

3. **Rapid iteration**: Debug agentic workflows locally with Inngest's Dev Server.

4. **Scalable for production**: Reliability and observability needed to understand and optimize customer workloads.

5. **Focus on AI engineering**: SDKs including AgentKit to define workflows in code.

## AgentKit

AgentKit is a framework for building and orchestrating AI agents, from single-model inference to multi-agent systems.

```javascript
// Define simple agents
const writer = new Agent({
  name: "writer",
  system: "You are an expert writer.",
  model: openai({ model: "gpt-4o", step }),
});

// Compose into networks of agents
const network = new Network({
  agents: [writer],
  defaultModel: openai({ model: "gpt-4o", step }),
})
```

Docs: https://agentkit.inngest.com/

## step.ai APIs

### step.ai.wrap
Wrap any AI SDK call to gain observability, metrics, datasets, and monitoring:

```javascript
const { text } = await step.ai.wrap("using-vercel-ai", generateText, {
  model: openai("gpt-4-turbo"),
  prompt: "What is love?"
});
```

### step.ai.infer
Offload inference requests to any API using Inngest's infrastructure. Reduces serverless compute costs while providing observability into every request/response.

## Trusted AI Companies
Replit, Cohere, Browser Use, Gumroad, Outtake
