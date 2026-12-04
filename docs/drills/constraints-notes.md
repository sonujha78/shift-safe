# SSF-7 notes: constraints and concurrent index

Files: constraints-run1-v7-failed.md (first run), constraints-v7-diagnosis.md (blocker capture), constraints-v7-fixed.md (retry with the fix).

## What and why
- V4 adds `CHECK (col IS NOT NULL) NOT VALID` (no scan), V5 validates it (only a SHARE UPDATE EXCLUSIVE lock, reads and writes continue), V6 sets NOT NULL and drops the helper checks, V7 builds `lower(email)` index with CONCURRENTLY outside a transaction (`V7__concurrent_email_index.sql.conf`: executeInTransaction=false).
- Every migration sets lock_timeout 3s and statement_timeout 60s at the top, and `ssf migrate` also sets them on the session.

## Results (run 1, under 150s of k6)
- V4 0.012s, V5 0.339s, V6 0.014s (Flyway execution times). Checks showed convalidated=false after V4 and true after V5. Final table: first_name and last_name NOT NULL, helper checks gone.
- V6 took 0.014s versus 0.339s for the two validation scans in V5, which is consistent with no full scan. Not verified with EXPLAIN or logs.
- k6: 36157 requests, 0 failed, p95 11.4 ms.

## What went wrong (kept on purpose)
1. squawk flagged V6 (SET NOT NULL, and DROP CONSTRAINT: 4 warnings). squawk lints one file at a time and cannot see that V5 validated the check. I added reviewed per-statement `-- squawk-ignore` waivers in V6 instead of disabling the rules globally.
2. V7 FAILED in run 1: "canceling statement due to lock timeout" (3s). I had expected success. The sampler also saw 5 samples with lock_waiters=1, where I expected 0. The failed CREATE INDEX CONCURRENTLY left an INVALID index (`idx_customers_lower_email ... INVALID`) and V7 stayed Pending in Flyway. A retry with `CREATE INDEX IF NOT EXISTS` could be skipped silently while the invalid index exists (not tested here), so the invalid index has to be dropped first.
3. Diagnosis run (second failure): the blocker was Flyway's own connection (`app=Redgate_Flyway`, `idle in transaction`, xact_age growing from 4s to 7s). Flyway docs say `postgresql.transactional.lock` should be false for CREATE INDEX CONCURRENTLY; with the default, CONCURRENTLY waits on Flyway's own open transaction. The 5 lock_waiters=1 samples in run 1 are probably the same thing, but run 1 had no blocker log, so that is an inference.
4. Fix: `-postgresql.transactional.lock=false` in `ssf/ssf` and `ssf/ci-flyway.sh`. Retry: V7 succeeded in 3.605s, blocker log empty, index indisvalid=true, k6 45s: 10832 requests, 0 failed, p95 10.78 ms.

## Open item
CI migrates an empty database that has V2's rows with first_name NULL and no backfill step, so I expect V5 to fail in CI. Predicted, not yet observed.
