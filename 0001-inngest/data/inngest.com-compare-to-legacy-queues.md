# Traditional Queues Weren't Built for Today's Workflows

Source: https://www.inngest.com/compare-to-legacy-queues?ref=footer-links

## Summary

Inngest delivers everything traditional queues lack — modern features, built-in orchestration, and zero overhead.

## Problems with Traditional Queues

- No native support for throttling, rate limiting, debouncing, or dynamic prioritization
- Cumbersome and complex workflow management spanning queues, workers, and crons
- Limited support for multi-tenant workloads
- Lack of job management capabilities including cancel, replay, status checks
- Insufficient built-in observability and monitoring tools

## Inngest: Durable Execution Platform

Inngest is more than a queue — it's a durable execution platform. Managing complex workflows with multiple queues, workers, and cron jobs increases complexity and the risk of errors.

With Inngest, workflows are modeled in code as functions and steps, simplifying the process. Built-in scheduling, batching, throttling, and multi-tenancy eliminate the need for managing infrastructure.

## Key Features

### Throttling and Rate Limiting
Manage throughput across functions. Handle spikes of traffic and ensure limited resources are protected, applying limits at a global or user-specific level.

### Fair, Multi-Tenant Concurrency
Built-in multi-tenant support allows for account and user-level management and concurrency in a single line of code. Eliminates noisy-neighbor issues.

### Declarative Cancellation
Automatically cancel functions whenever events happen in your system — without API calls, recording job IDs, or storing state.

### Step Function Orchestration
Simplify workloads that typically span multiple queues and workers by writing step functions that define multi-stage workflows directly in code. All business logic and context stays in one easy to understand function, not spread across multiple workers.

### Debouncing
Prevent wasted work and costs by debouncing functions automatically.

### Native Batch Processing
Combine multiple requests into a single function for high-volume, low-cost execution — no code or infrastructure changes required.

### Comprehensive Built-in Observability
Monitor workflow performance and address issues as they arise — troubleshoot quickly, identify bottlenecks, and continuously optimize without relying on external tools.

### Sleep, Scheduling, and Cron
Built-in scheduling to pause or schedule jobs for minutes or weeks into the future. Create cron jobs alongside queued jobs with a cron expression trigger.

### Dynamic Prioritization
Push important jobs to the front of the queue while ensuring fairness and QoS for other users, with a single line of code.

## Language & Platform Support

**Languages**: TypeScript, Python, Go

**Infrastructure**: Vercel, Netlify, AWS, GCP, Azure — runs in your own infrastructure on serverless, servers, or edge.

## Example: Dynamic Priority

```javascript
const dynamicPriorityFn = inngest.createFunction(
  {
    id: 'sync-account-data',
    priority: {
      run: 'event.data.isOnboarding ? 120 : 0'
    }
  },
  { event: 'integrations/slack.sync' },
  async ({ event, step }) => {
    // your code
  }
)
```
