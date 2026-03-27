# inngest.com - Homepage

Source: https://inngest.com/

## Tagline

Make **any** code durable by default.

Workflows, agents, endpoints, background jobs—however it's written, wherever it runs—Inngest makes it unbreakable.

## Trusted in production by

Replit, SoundCloud, Cohere, TripAdvisor, Resend, Outtake

## Core Value Proposition: Ship products. Not infrastructure.

### Infraless
Your orchestration engine shouldn't dictate how you write production code. Wrap functions in Steps to automate retries, recovery, and flow without added infrastructure. `step.run` and done.

### Agnostic
Inngest was built for change. Run anywhere (edge, serverless, traditional), from any trigger (API calls, webhooks, schedules), on any code (agents, endpoints, cron).

### Observable
Focus on logic, not instrumentation. Data about your runs lives where runs happen. So you can query, cancel, or replay without grepping logs across systems.

## SDK Building Blocks

SDKs provide primitives: `step.run`, `step.ai`, `step.sleep`.

One-command setup:
```
$ npx --ignore-scripts=false inngest-cli dev
```

Provides instant traces (structured logs and real-time traces including every prompt/response pair) with one CLI command.

## Deploy Anywhere

Deploy Inngest workflows to any cloud provider. Supports automate retries, recovery, and flow. Inngest automatically retries on error, while ensuring efficient runs via throttling, batching, and prioritization. If something breaks, Inngest picks up where it left off.

## Flow Control

Dynamically allocate resources to AI workflows with concurrency keys, throttling, and more:
- **Fairness**: Eliminate noisy-neighbor issues to scale efficiently as user base grows.
- **Concurrency**: Control parallel execution.
- **Priority**: Dynamic prioritization of jobs.

## Recovery Tools

- **Replay**: Re-run failed workflows in bulk. Forget dead-letter queues.
- **Bulk Cancellation**: Cancel runs at scale.
- **Metrics**: Alerting and monitoring.

## Trust & Security

- SOC 2 Compliant
- E2E Encryption
- SSO & SAML
- 100K+ executions per second
- Low latency
- HIPAA BAA Available

## SDKs Available

- TypeScript: inngest/inngest-js
- Python: inngest/inngest-py
- Go: inngest/inngestgo
- Kotlin: inngest/inngest-kt
- AgentKit: inngest/agent-kit

## Testimonials

- **Aomni** (David Zhang, Founder): "For anyone who is building multi-step AI agents, I highly recommend building it on top of Inngest, the traceability it provides is super useful, plus you get timeouts & retries for free."
- **SoundCloud** (Matthew Drooker, CTO): "Our context switching dropped significantly, because the code is just business logic."
- **Otto** (Sully Omar, CEO): "Inngest completely transformed how we handle AI orchestration for us."
- **GitBook** (Johan Preynat, Engineering Lead): "When we read our code base, we can immediately understand what it is and what it does."
