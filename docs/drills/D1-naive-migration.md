# D1 naive one-transaction migration on a sandbox copy (2026-12-04T11:02:43Z)
## expected (written before the run)
- project doc: requests stall while the lock is held; p95 and failures spike. This is the baseline that shows why the safe way exists.
- my refined prediction: the naive transaction (SET NOT NULL scan + non-concurrent CREATE INDEX, no timeouts) takes a few seconds (guess 3 to 10s); almost all requests queue meanwhile; with the open-model k6 the p95 goes above 300 ms and the max latency is about the transaction duration.
- my doubt about the doc: failed requests are probably 0 (a stall is not an error). If failures appear, they would be timeouts.
- baseline (20s, no migration): 0 failed, p95 < 300 ms
## actual
dumped live db: 27M
restored into sandbox in 5s; restore log lines: 0
sandbox rows: 2095940
sandbox prep: last_name is nullable, rows with NULL last_name: 0
sandbox app is healthy
-- baseline (open model, 20s, no migration)
    ✓ 'p(95)<300' p(95)=5.32ms
    ✓ 'rate==0' rate=0.00%
    checks_failed......: 0.00%   0 out of 5205
    ✓ get 200
    ✓ post 201
    http_req_duration..............: avg=3.2ms  min=863.34µs med=2.93ms max=38.24ms p(90)=4.63ms p(95)=5.32ms
    http_req_failed................: 0.00%  0 out of 5205
    http_reqs......................: 5205   260.203069/s
open ✓ [ 100% ] 0000/0100 VUs  20s  200.00 iters/s
-- naive migration at about 15s into a 60s run
[11:03:34.218] BEGIN naive migration (no lock_timeout, no statement_timeout, one transaction)
Timing is on.
BEGIN
Time: 0.085 ms
ALTER TABLE
Time: 161.448 ms
CREATE INDEX
Time: 3746.182 ms (00:03.746)
COMMIT
Time: 1.641 ms
[11:03:38.257] COMMIT done
naive migration wall time (incl. docker exec): 4.02s
k6 exit code: 0 (99 means a threshold failed)
-- k6 during naive migration
    ✓ 'p(95)<300' p(95)=11.46ms
    ✓ 'rate==0' rate=0.00%
    checks_failed......: 0.00%   0 out of 15230
    ✓ get 200
    ✓ post 201
    http_req_duration..............: avg=73.97ms min=766.04µs med=2.83ms max=3.93s p(90)=5.04ms p(95)=11.46ms
    http_req_failed................: 0.00%  0 out of 15230
    http_reqs......................: 15230  253.820832/s
    dropped_iterations.............: 343    5.716385/s
open ✓ [ 100% ] 0000/0443 VUs  1m0s  200.00 iters/s
-- sampler: peak lock_waiters 10, samples with lock_waiters>0: 7
sandbox after: last_name attnotnull=true
sandbox index: idx_sbx_naive_email_created valid=true

## result summary and deviations (written after the run)
- Naive migration: 4.02s wall (SET NOT NULL 161 ms, CREATE INDEX 3746 ms, COMMIT 1.6 ms). Sandbox only; the live lab was not touched.
- k6 open model (200 iters/s, 60s): 15230 requests, 0 failed, p95 11.46 ms (baseline 5.32 ms), avg 73.97 ms (baseline 3.2 ms, about 23x), max 3.93 s (baseline 38 ms), dropped_iterations 343, peak lock_waiters 10 (7 samples above 0).
- Doc expectation "p95 and failures spike" was NOT reproduced: p95 stayed low and failures were 0. My own prediction that p95 would go above 300 ms was wrong; my doubt about 0 failures was right.
- What did spike: average latency, max latency (3.93 s, about the duration of the transaction, 0.161 + 3.746 s), dropped iterations and lock waiters.
- Explanation (my reasoning, not measured separately): a non-concurrent CREATE INDEX blocks writes only, reads continue. About 30% of iterations are POSTs, so roughly 0.3 x 200/s x 3.9 s = 230 requests (about 1.5% of 15230) stalled, below the 5% that decides p95. p95 hides this stall; look at max, dropped iterations and lock waits. p99 was not measured.
- dropped_iterations 343: the load generator could not start all planned iterations; cause not verified.
- SET NOT NULL took 161 ms with a full scan here, versus 0.014 s for V6 in the lab (validated CHECK first). Same table scale (about 2M rows) but separate runs, so only indicative.
