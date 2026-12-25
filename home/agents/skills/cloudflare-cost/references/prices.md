# Cloudflare prices

Checked 2026-12-25, in US dollars. Included amounts are per account per month on Workers Paid ($5 a month), unless the row says otherwise.

| Operation | Included | Then |
| --- | --- | --- |
| Worker request | 10 million | $0.30 / million |
| Worker CPU | 30 million ms | $0.02 / million ms |
| Static asset request | Unlimited | Free, unless Workers Cache is on |
| D1 rows read | 25 billion | $0.001 / million |
| D1 rows written | 50 million | $1.00 / million |
| D1 storage | 5 GB | $0.75 / GB-month |
| KV read, including a missing key | 10 million | $0.50 / million |
| KV write, delete or list | 1 million each | $5.00 / million |
| KV storage | 1 GB | $0.50 / GB-month |
| Durable Objects request | 1 million | $0.15 / million |
| Durable Objects duration | 400,000 GB-s | $12.50 / million GB-s |
| Durable Objects SQLite rows read | 25 billion | $0.001 / million |
| Durable Objects SQLite rows written, `setAlarm()` included | 50 million | $1.00 / million |
| Durable Objects SQLite storage | 5 GB-month | $0.20 / GB-month |
| Queues operation (about 3 per message) | 1 million | $0.40 / million |
| R2 Class A (write, list) | 1 million | $4.50 / million |
| R2 Class B (read) | 10 million | $0.36 / million |
| R2 storage | 10 GB-month | $0.015 / GB-month; $0.0185 from 2027-01-01 for new subscriptions, 2027-03-15 for existing ones |
| Workers AI | 10,000 Neurons a day | $0.011 / 1,000 Neurons |
| Logs and traces, ingested | 50 GB | $0.25 / GB |
| Logs and traces, stored | 10 GB-month | $0.10 / GB-month |

Free plan, per day: 100,000 Worker requests, 5 million D1 rows read, 100,000 D1 rows written, 100,000 KV reads, 1,000 each of KV writes, deletes and lists. Past a D1 or KV limit, operations fail until 00:00 UTC.

| Limit | Value |
| --- | --- |
| Rate limiting binding | Period of 10 or 60 seconds; counts per location, approximate |
| WAF rate limiting on the Free plan | 1 rule, by IP, 10-second period and block, matching path or verified bot only |
| Spending limit | One for Workers (requests and CPU), one for Durable Objects (not stored data); blocks until the next billing period or until you change it |
| Budget alert | On by default at $10 for eligible pay-as-you-go accounts |

Sources:

- [Workers, D1, KV, Durable Objects, Queues](https://developers.cloudflare.com/workers/platform/pricing/), [Durable Objects](https://developers.cloudflare.com/durable-objects/platform/pricing/), [KV](https://developers.cloudflare.com/kv/platform/pricing/), [KV expiry](https://developers.cloudflare.com/kv/reference/faq/), [D1 indexes](https://developers.cloudflare.com/d1/best-practices/use-indexes/), [D1 metrics](https://developers.cloudflare.com/d1/observability/metrics-analytics/)
- [R2](https://developers.cloudflare.com/r2/pricing/), [Workers AI](https://developers.cloudflare.com/workers-ai/platform/pricing/), [logs and traces](https://developers.cloudflare.com/observability/pricing/), [static assets](https://developers.cloudflare.com/workers/static-assets/billing-and-limitations/), [Workers Cache](https://developers.cloudflare.com/workers/cache/)
- [Spending limits](https://developers.cloudflare.com/billing/manage/spend-management/), what the [Workers](https://developers.cloudflare.com/workers/platform/spend-management/) and [Durable Objects](https://developers.cloudflare.com/durable-objects/platform/spend-management/) limits stop, [default budget alert](https://developers.cloudflare.com/changelog/post/2026-06-15-budget-alerts-default-on/)
- [Rate limiting binding](https://developers.cloudflare.com/workers/runtime-apis/bindings/rate-limit/), [WAF rate limiting](https://developers.cloudflare.com/waf/rate-limiting-rules/), [AI crawler policies](https://developers.cloudflare.com/bots/additional-configurations/block-ai-bots/), [`robots.txt`](https://developers.cloudflare.com/bots/additional-configurations/managed-robots-txt/), [Bot Fight Mode](https://developers.cloudflare.com/bots/get-started/bot-fight-mode/)
- [`workers.dev`](https://developers.cloudflare.com/workers/configuration/routing/workers-dev/), [version URLs](https://developers.cloudflare.com/workers/versions-and-deployments/version-urls/)
