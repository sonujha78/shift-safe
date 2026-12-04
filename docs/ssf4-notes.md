# SSF-4 notes: expand and dual write

## What and why
- V3 (`ADD COLUMN first_name, last_name`, both nullable) is a metadata-only change: Flyway reported 0.016s for it while k6 ran (7261 requests, 0 failed, p95 11.86 ms). V3 first reached the repo as the "fix" in PR #1 of SSF-3 and was applied locally in SSF-4.
- App v2 writes full_name plus first_name and last_name (split at the first space; single word -> last_name is an empty string) and still reads full_name. API responses are unchanged.

## Decision: what v2 does against the old schema
v2 refuses to be healthy on the old schema: /health returns 503 and writes fail with 500 (tested, compat tests A3 and A4). So the order is always expand first, then deploy v2. During a rolling replace the 503 stops the roll before a bad replica takes traffic.

## Compatibility tests
tests/compat.sh runs on a scratch database (ssf-compat-db) and removes its containers. Result: 12 of 12 passed (docs/drills/compat-tests.md). v1 against the expanded schema works and leaves first/last NULL.

## Known edge
Names with repeated spaces ("A  B") are split on the first space only; the consistency check in SSF-6 must account for this.
