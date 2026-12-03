# Shift-Safe: Zero-Downtime Database Migrations

Zero-downtime PostgreSQL schema migrations using expand/contract, CI migration linting, resumable backfills and drilled rollback.

> Scenario: Friday evening, one line `ALTER TABLE customers ALTER COLUMN first_name SET NOT NULL` on a 2M-row table. It takes a lock, writes queue up, checkout is down. Shift-Safe changes a live schema without dropping a request, and proves it with continuous load, failure drills and a tested rollback.

Everything is free and local. All names are prefixed `ssf-` and all ports are 24000 or higher.

## Stack

PostgreSQL 16, Flyway Community, Python + FastAPI + psycopg 3, nginx, squawk, k6, GitHub Actions, Docker Compose, Bash CLI (`ssf`).

## Roadmap

- [x] SSF-0 Repository and README
- [x] SSF-1 Orders service v1 and the lab
- [x] SSF-2 Migration baseline (Flyway, lock_timeout, statement_timeout)
- [x] SSF-3 CI gate for migrations (squawk)
- [ ] SSF-4 Expand and dual write (app v2)
- [ ] SSF-5 Resumable backfill
- [ ] SSF-6 Switch reads and prove consistency (app v3)
- [ ] SSF-7 Constraints and index the safe way
- [ ] SSF-8 Contract with a guard
- [ ] SSF-9 Watch and drift tools
- [ ] SSF-10 Drills (D1 to D9) with evidence
- [ ] SSF-11 Wrap-up, final docs, cleanup

## License

MIT
