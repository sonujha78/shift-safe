# SSF-8 notes: guarded contract

## Design (and one deviation from the project doc)
- The doc says "drop full_name in V8". full_name is NOT NULL, so an app that stops writing it would fail every insert. I added a step: V8 = `DROP NOT NULL` on full_name, V9 = `DROP COLUMN full_name`. Drop is therefore V9, not V8.
- Release order: `ssf switch on` (v3 reads first/last) -> V8 -> roll to app v4 (never touches full_name, always reads first/last) -> 10 minute bake -> `ssf contract`.
- V8 carries a reviewed squawk waiver (`ban-drop-not-null`) and V9 one (`ban-drop-column`), both inline with the reason. The first lint of V8 warned; I had expected 0 issues.
- `ssf migrate` stops at V8 (`EXPAND_TARGET=8`); V9 runs only through `ssf contract`.
- Guards (all are checked and reported before refusing): [1/3] both replicas run ssf-app:v4 for at least 600s (container uptime), [2/3] a non-empty pg_dump in backups/ no older than 900s, [3/3] approvals/contract-V9.approved exists. This is one more guard than the doc asks for (the v4 check).
- `ssf check` ignores rows where full_name is NULL (rows written by v4) and reports "column is gone" after V9.

## Results (docs/drills/contract.md)
- Refusal test without drill (contract-refusal-1.md): 4 guards failed as expected, V8 and V9 stayed Pending.
- Drill under 900s of k6: 216712 requests, 0 failed, p95 10.49 ms, max 1.07s. lock_waiters 0 in all 1518 samples, peak connections 15.
- V8 execution 0.012s, V9 execution 0.007s. Backup 37M in 3s. Contract applied with all guards OK, full_name present = 0 afterwards.
- The stale-backup refusal (step 7) was simulated with `touch -d '20 minutes ago'`, not a real 15 minute wait.
- Latency note: the three runs that restarted app replicas (rollout, switch drill, this drill) each show a max near 1.07 to 1.08s; the six runs without a restart show a max under 66 ms. Correlation only, cause not investigated.

## Kept for later
- backups/ is not committed (gitignored). The dump taken just before contract (`ssf-20261204T103151Z.dump`, 37M) is the one for the D9 restore drill in SSF-10.
