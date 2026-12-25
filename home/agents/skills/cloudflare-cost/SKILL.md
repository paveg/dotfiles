---
name: cloudflare-cost
description: "Finds and fixes what could make a Cloudflare bill jump: public routes, D1 scans, KV writes, rate limits, bots, logs and alerts. Use when designing or reviewing a Worker's public routes, D1 schema or KV use, when estimating Cloudflare cost before a release, or when a Cloudflare bill or usage spikes."
---

# Cloudflare cost

Prices and limits are in [prices](references/prices.md). If its date is
more than a month old, or the work depends on a feature or setting named
here, check the current docs first: search them with a Cloudflare docs MCP
tool if one is connected, otherwise fetch the linked pages. If you can
reach neither, say that the values are as of that date.

## Audit

Change nothing yet, and never load-test production.

1. List every route that answers without sign-in: pages, API, OAuth, MCP,
   webhooks, images, sitemap, search, pagination, unknown URLs, `HEAD`,
   `workers.dev` and version URLs. Check that pages that look static do
   not run the Worker: read `main`, `assets.run_worker_first` and
   `cache.enabled`, also in config a framework generates.
2. Count the billed operations of one request per route: Worker request,
   CPU, D1 rows read and written, KV, R2, Durable Objects, Queues,
   Workers AI, logs and paid external APIs. Read the source of libraries
   that hold a binding: sessions, OAuth and rate limits can write or
   delete KV even on requests they refuse.
3. Measure D1 on a local database with production-sized data.
   - Run queries through a Worker binding or `getPlatformProxy()` and read
     `meta.rows_read` and `meta.rows_written`. `wrangler d1 execute
     --local` does not return them (4.177.0).
   - Look for `SCAN` and `USE TEMP B-TREE` in `EXPLAIN QUERY PLAN`, and
     for N+1 queries. `COUNT(*)`, `OFFSET` and `LIKE '%…%'` read the rows
     they pass over even with an index. Test `LIKE` with a word that
     matches nothing, since `LIMIT` hides the scan for a common one.
4. Read 30 days of usage by day, Worker and database from the GraphQL
   Analytics API; D1 keeps 31 days. `d1QueriesAdaptiveGroups` or
   `wrangler d1 insights <db> --sort-by=reads --time-period=7d` gives it
   by query. For a day that jumps, find the route and user agent.
5. Estimate each route's month for 1 IP and for 20 IPs, each sending as
   fast as the limits allow:

   `requests per second × 2,592,000 × IPs × operations per request × price`

   Where nothing limits a route, assume 10 requests a second per IP and
   say that it is an assumption. One IP at 1 a second sends 2.6 million
   requests a month: $13 at one KV write each, or $26 at 10,000 D1 rows
   each, before included amounts.

Report the conclusion, the routes by 20-IP cost, dearest first, and the
fixes. Mark each value as measured, read from code or guessed, and list
what you could not check. Say that the estimate is a month of constant
abuse, not the current bill.

## Fix, in this order

1. **Make the request cheaper.**
   - Serve what does not change per request as static assets.
   - Add the index, page by cursor, and store totals instead of counting.
     An index costs one more row written per write to its column, and
     creating it writes one row per existing row.
   - Keep no state for a sender who has not signed in. Put it in the URL or
     a signed value, and validate it again on submit.
   - Before a KV delete that is usually a miss, read the key: a delete costs
     10 times a read. Prefer `expirationTtl`, since expiry is free.
   - Cap history tables by count and age. Delete old rows in the same batch
     as the write, or in a daily cron.
   - Workers Cache (`cache.enabled`) saves CPU and D1 on a hit, but bills
     every request, static assets included. Price it before turning it on.
   - Limit the body size of a public `POST` before parsing it, and lower
     `limits.cpu_ms` to stop a runaway request.
   - Log less: set `observability.logs.head_sampling_rate` below 1, or
     `invocation_logs` to false. Both default to logging every request.
     Do not send errors anyone can trigger to a metered service.
2. **Stop bots before the Worker.** Rules on your own zone do not affect
   `workers.dev`: serve from your domain and set `workers_dev` and
   `preview_urls` to false.
   - Add a WAF rate limiting rule for the dear paths. Check that search
     engines, link previews and real API and MCP clients still pass. That a
     blocked request is not billed as a Worker request is likely, but not
     confirmed in the docs.
   - `robots.txt` is voluntary. Use it, but do not count on it.
   - To stop AI training crawlers, set Training to Disallow and turn on Bot
     Preference Sync under Security Settings. Block also stops crawlers
     that serve search as well as training. Leave Agent on Allow, since it
     covers assistants acting for a user.
   - Bot Fight Mode covers the whole domain, cannot be skipped by a rule
     and may challenge API traffic. Do not turn it on for a domain that
     serves an API, an app or MCP.
3. **Limit what is still dear in the Worker** with the rate limiting
   binding, not KV: a KV counter bills a read and a write per request.
   - Key by account or API key where there is one. People behind one IP
     share its count, and an attacker can use many. Weigh dear operations
     with `delta`.
   - Check a per-IP limit first, then a ceiling with one constant key, so
     that one address cannot use up the ceiling. Enough addresses still
     can, which locks everyone out: use a ceiling only on rare operations
     such as registration, and skip optional writes instead of refusing.
   - Counts are approximate and per Cloudflare location, so the ceiling is
     per location too. A strict global limit needs a Durable Object, which
     is billed as well.
   - The Worker has already started, so a refused request still costs a
     Worker request.

## Notice and stop

| Control | Covers | Stops usage | Delay |
| --- | --- | --- | --- |
| Budget alert (email) | Whole account | No | Next day |
| Workers spending limit | Requests and CPU of every Worker in the account | Yes, cron Workers too; static assets stay up | Not instant |
| Durable Objects spending limit | Requests, duration and storage operations of every object in the account | Yes, new requests and SQL; stored data is still billed | Not instant |
| Workers Free plan | Daily limits on Workers, D1 and KV | Yes, until 00:00 UTC | None documented |
| Daily usage check (below) | What the query reads | No | Next day |

- Suggest a spending limit, but let the user choose the amount: reaching it
  takes down every Worker, or every Durable Object, until the next billing
  period or a change.
- An experiment that fits the Free plan can go in a separate account on
  that plan, where queries past the limit fail instead of costing money.
- One daily usage check per account is enough. It reads yesterday's
  usage, prices it, and posts to chat from a threshold such as $1. Run it
  outside that account's Workers, such as in a scheduled CI job: a Workers
  spending limit stops cron Workers, and with them the report. Price it
  before the included amounts, which would hide the first days of a
  surge. The token needs only Account Analytics Read.
- Treat a non-empty `errors` as a failure even with HTTP 200, and report a
  failed check. Silence must mean low usage.

```graphql
query ($account: string!, $day: Date!) {
  viewer {
    accounts(filter: { accountTag: $account }) {
      workersInvocationsAdaptive(limit: 1, filter: { date: $day }) { sum { requests cpuTimeUs } }
      d1AnalyticsAdaptiveGroups(limit: 1, filter: { date: $day }) { sum { rowsRead rowsWritten } }
      kvOperationsAdaptiveGroups(limit: 100, filter: { date: $day }) { sum { requests } dimensions { actionType } }
    }
  }
}
```

This leaves out R2, Durable Objects, Queues, Workers AI and logs. Add the
ones the account uses.

## Before you finish

- Put rows read or operations per request, before and after, in the PR.
- Hold the fix with a test: refused and unauthenticated paths write
  nothing, and `rows_read` stays under a maximum.
- Ask before a production deploy, a production migration, a Cloudflare
  setting change or a paid feature.
