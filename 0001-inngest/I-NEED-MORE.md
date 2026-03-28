# Additional Sources — Status

## Downloaded (Round 2)

1. ~~https://inngest.com/compare-to-temporal~~ — Downloaded. Key finding: Temporal requires 3 files, proxied runtime, manual versioning, weeks to production.
2. ~~https://inngest.com/ai~~ — Downloaded. Key finding: AgentKit framework, step.ai.wrap/infer APIs, supports RAG/multi-model chains/GraphRAG/etc.
3. ~~https://inngest.com/pricing~~ — Downloaded. Key finding: Free tier 50K executions, Pro $75/mo (1M), volume discounts at scale.
4. ~~https://inngest.com/blog/building-durable-agents~~ — Downloaded. Key finding: 5 ways agents break in production + fixes (context engineering guide).
5. ~~https://inngest.com/blog/three-patterns-you-need-for-agentic-systems~~ — Downloaded. Key finding: Sync/async/scheduled sub-agent patterns, generic > specialized agents.
6. ~~https://inngest.com/blog/your-agent-needs-a-harness-not-a-framework~~ — Downloaded. Key finding: Utah reference impl, harness philosophy, context pruning strategies.

## Still Needed

### Links
1. **https://inngest.com/docs** — Full API reference and advanced configuration patterns.
2. **https://github.com/inngest/agent-kit** — AgentKit source code and detailed documentation.
3. **https://github.com/inngest/utah** — Utah source code to study implementation patterns firsthand.
4. **https://inngest.com/blog/simplifying-queues-modern-kafka-alternative** — Inngest vs. Kafka comparison.
5. **https://github.com/inngest/inngest** — Open-source server to understand self-hosted limitations.

### Open Inquiries

1. **Inngest self-hosted limitations**: The open-source server (https://github.com/inngest/inngest) — what features are missing vs cloud? Is it production-ready? What's the operational burden?
2. **Celery checkpointing libraries**: Are there existing patterns (e.g., django-celery-results, custom middleware) that approximate step-level memoization? How close can you get to Inngest's model?
3. **Real-world cost comparison**: For a typical AI agent loop (10 iterations, 3 tool calls each), what's the cost on Inngest (execution pricing) vs Celery (infra cost) vs Temporal (cloud pricing)?
4. **Inngest Python SDK maturity**: How complete is the Python SDK compared to TypeScript? Does it support all step.ai APIs?
