# SSF-5 backfill run under load (2026-12-04)
## expected (written before the run)
- k6 (300s, 20 VUs): 0 failed requests, p95 < 300 ms
- lock_waiters stays 0 in the sampler
- backfill FINISHED, checkpoint rows_done = 2003600, state finished, rows_still_null = 0
- my time guess: 2 to 4 minutes (a guess)
## actual
- Backfill FINISHED in 294.8s, 1379 batches, 0 pauses. Checkpoint: rows_done=2003600, state finished. rows_still_null=0.
- k6: 72200 requests, 0 failed, p95=10.9 ms, max=65.7 ms. Both thresholds passed.
- Sampler: 144 readings, lock_waiters=0 every time. Peak connections 16 (from the sampler file, computed afterwards).
- Consistency: rows where full_name <> first_name||' '||last_name = 0.
## deviations from expected
- Time was 294.8s, above my 2 to 4 minute guess.
- 1379 batches instead of about 401: the loop keeps walking ids of rows that load inserted after START (v2 already filled them), so most late batches update 0 rows. Not a correctness problem, just wasted batches. Possible fix: stop at the max_id seen at START. Not changed yet.
- My first command to compute max connections had a sort bug and printed an error; the 16 above is a corrected recomputation from the same sampler file.
- The PAUSED path was not hit in this run (0 lines), so it was tested separately: docs/drills/backfill-pause-test.md.
## evidence
docs/results/backfill-run1.log, backfill-lock-sampler.txt, backfill-under-load.txt, backfill-under-load.json

## correction (added after D2 run 1)
- I called the extra batches (1379 instead of about 401) "wasteful, not a correctness problem". D2 run 1 showed more: the backfill loop does not finish while new rows keep arriving, so its FINISHED time simply follows the end of the load. In SSF-5 it finished at 05:05:23, when the 300s k6 run ended. Fix: stop at the max id seen at START (done before D2 run 2).
