---
paths:
  - "**/wrangler*.{json,jsonc,toml}"
  - "**/{cloudflare,void}.config.ts"
  - "**/{migrations,drizzle}/**/*.sql"
---

# Cloudflare cost

For Cloudflare projects only.

- Assume crawlers request every public URL without pause. D1, KV and R2 have no spending limit, and budget alerts stop nothing.
- Serve what is the same for everyone as static assets, which are free. Keep `run_worker_first` to the paths that need it.
- D1 bills rows scanned, not rows returned. Every query a public route runs needs an index and a `LIMIT`; check it with `EXPLAIN QUERY PLAN` and `meta.rows_read`.
- A public `GET` or `HEAD` writes nothing, including what libraries write for sessions and rate limits.
- A per-IP limit allows its cost once per IP. Make each request cheaper first, then limit.
- Give every table or key space that grows per request a maximum count or an expiry.
- Ask before a production deploy or migration, a Cloudflare setting change or a paid feature. Never load-test production.
- For an audit, an estimate, bot rules or alerts, use the `cloudflare-cost` skill.
