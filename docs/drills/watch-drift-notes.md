# SSF-9 notes: watch and drift

## What and why
- `ssf watch` shows three things: transactions older than 5 seconds, queries waiting on locks (with blocked_by pids), and the maximum lock wait. `ssf watch -f` repeats every 2 seconds.
- `ssf drift` builds a scratch database (`ssf-drift-db`) from migrations/ in the real release order (V3, backfill, the rest), takes `pg_dump -s` of the scratch and of the live database, and diffs them. Exit codes: 0 no drift, 1 drift, 2 error. The scratch container is removed on exit.
- Normalisation (so the diff is not fake): comment lines and the random `\restrict` token lines of newer pg_dump are stripped; schema `ssf_ops` is excluded (backfill checkpoint table, tool state outside Flyway).
- Limit: the dump uses --no-owner --no-privileges, so drift covers tables, columns, constraints and indexes, not GRANTs, owners or data.

## What went wrong first (kept on purpose)
- Run 1 of `ssf drift` FAILED (exit 2) with the same V5 error as CI (`check constraint "customers_first_name_not_null" ... is violated by some row`): I migrated the scratch database in one go and forgot the lesson from SSF-7 (expand, backfill, then the rest). File: watch-drift-baseline-run1-drift-failed.md.
- Fix: the scratch build now runs V3, ssf/backfill.py, then the rest; the scratch dump also excludes ssf_ops because the backfill creates it there too.
- Run 2: NO DRIFT in 35.7s total (my guess was 1 to 2 minutes, so it was faster than I expected).

## Results
- Idle baseline: `ssf watch` 0 rows in all sections, max_lock_wait_s 0.
- Watch drill: with a holder of an ACCESS EXCLUSIVE lock (xact_age 8s) and one waiter (waited 7.1s, blocked_by the holder), both showed up; max_lock_wait_s 7.1, waiting 1. The waiter also appears in the "older than 5 seconds" list, because it waits inside a transaction. I had not expected that.
- Drift drill (this is also the evidence for D8): a manual `CREATE INDEX idx_manual_drift_probe` was reported as `+CREATE INDEX idx_manual_drift_probe ON public.customers USING btree (created_at);`, exit 1; after dropping it, NO DRIFT, exit 0.
