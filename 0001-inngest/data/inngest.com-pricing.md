# Inngest Pricing

Source: https://inngest.com/pricing

## Plans

### Hobby — $0/mo (always free)
- 50,000 executions/month included
- 5 concurrent steps
- 50 realtime connections
- 3 users
- Unlimited branch and staging envs
- Logs, traces, and observability
- Basic alerting
- Community support
- 24-hour trace retention

### Pro — Starting at $75/mo
- 1M executions included (up to 20M add-on)
- 100+ concurrent steps
- 1000+ realtime connections
- 15+ users
- Granular metrics (15-min granularity)
- 7-day trace retention
- Higher usage limits and throughput

### Enterprise — Contact us
- Custom executions
- 500–50k concurrent steps
- 1000+ realtime connections
- Custom users
- SAML, RBAC, audit trails
- Exportable observability (Datadog integration)
- 90-day trace retention
- Dedicated Slack channel ($200 add-on otherwise)
- HIPAA BAA available

## Usage-Based Pricing (Executions)

| Volume | Price per execution |
|---|---|
| 1m–5m | $0.000050 |
| 5m–15m | $0.000025 |
| 15m–50m | $0.000020 |
| 50m–100m | $0.000015 |
| 100m+ | Contact us |

First 50k executions every month are free. Automatic volume discounts.

## Execution Definition
Each run or step in your code counts as one execution. Formula: (runs × steps per run) + runs = total executions.

Example: 30,000 runs × 2 steps = 90,000 executions → fits in Hobby tier.

## Events Pricing
- Hobby: 100k/mo included
- Pro: 5m/mo included, then $0.50 per 1m
- Enterprise: Custom

## Additional Pricing
- Extra concurrency (Pro): $25 per 25
- Extra users (Pro): $10/user
- Extra workers (Pro): $10/worker
- Advanced observability: $300
- HIPAA: Add-on
