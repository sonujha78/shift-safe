# D4 long transaction, then a migration, on a sandbox copy (2026-12-04T11:06:30Z)
## expected (written before the run)
- project doc: the migration gives up at lock_timeout (3 s), app traffic is unaffected, a retry after closing the transaction succeeds.
- attempt 1 fails with 'canceling statement due to lock timeout' after about 3 s of waiting; nothing is applied (column absent, no history row for V10).
- my doubt about 'traffic unaffected': the waiting ALTER holds a place in the lock queue, so app queries on customers queue behind it until the lock_timeout fires. I expect queries waiting on locks, max latency around 3 s, 0 failed requests. Whether p95 crosses 300 ms I cannot say in advance (about 3 s x 200/s = 600 requests, around 5% of the run, so borderline).
- attempt 2, after the long transaction is closed, succeeds and the column exists.
## actual
dumped live db: 27M
sandbox rows: 2095940, schema history rows: 9
sandbox app is healthy
[11:06:56.189] opening a long transaction (SELECT, then pg_sleep(25)) that keeps a lock on customers
long transaction check: 1 session, xact_age 00:00:04
-- attempt 1 [11:07:00.342]
queries waiting on locks about 3 s into attempt 1 (query text : count):
ERROR:  aggregate functions are not allowed in GROUP BY
LINE 1: ...t(regexp_replace(query,'\s+',' ','g'),50)||' : '||count(*) F...
                                                             ^
attempt 1 exit code 1, wall time incl. docker/JVM start 4.77s
Migrating schema "public" to version "10 - d4 probe"
ERROR: Migration of schema "public" to version "10 - d4 probe" failed! Changes successfully rolled back.
Message    : ERROR: canceling statement due to lock timeout
Message    : ERROR: canceling statement due to lock timeout
column d4_probe present after attempt 1: 0
history row for version 10 after attempt 1: 0
long transaction still open before retry: 0
-- attempt 2, after the long transaction is closed [11:07:23.599]
attempt 2 exit code 0
Migrating schema "public" to version "10 - d4 probe"
Successfully applied 1 migration to schema "public", now at version v10 (execution time 00:00.009s)
column d4_probe present after attempt 2: 1
history row for version 10 after attempt 2: 1 success=true
k6 exit code: 0 (99 means a threshold failed)
-- k6 over the whole run
    ✓ 'p(95)<300' p(95)=9.45ms
    ✓ 'rate==0' rate=0.00%
    checks_failed......: 0.00%   0 out of 15330
    ✓ get 200
    ✓ post 201
    http_req_duration..............: avg=47.04ms min=875.66µs med=2.87ms max=3.01s p(90)=5.31ms p(95)=9.45ms 
    http_req_failed................: 0.00%  0 out of 15330
    http_reqs......................: 15330  255.479744/s
    dropped_iterations.............: 253    4.216332/s
open ✓ [ 100% ] 0000/0351 VUs  1m0s  200.00 iters/s
-- sampler: peak lock_waiters 11, samples with lock_waiters>0: 5

## result summary and deviations (written after the run)
- Attempt 1 failed with "canceling statement due to lock timeout", Flyway rolled it back; column absent and no history row for V10 afterwards. Attempt 2, after the long transaction had closed, applied V10 in 0.009s (success=true), column present.
- k6 open model over 60s (200 iters/s): 15330 requests, 0 failed, p95 9.45 ms, avg 47.04 ms, max 3.01 s (about the 3 s lock_timeout), dropped_iterations 253, peak lock_waiters 11 in 5 samples.
- Doc expectation "app traffic is unaffected" is only partly true: failures 0 and p95 unaffected, but average and max latency rose clearly. My explanation (not measured): the waiting ALTER holds a place in the lock queue, so later queries on customers (reads too) queue behind it until lock_timeout cancels it. About 3 s x 200/s = 600 arrivals is about 4% of 15330, below the 5% that decides p95.
- Bug in my script: the per-query "waiting on locks" breakdown failed with "aggregate functions are not allowed in GROUP BY", so I have no per-query evidence of who waited. The sampler counts all lock waiters, including Flyway's own ALTER, so "11 = Flyway + about 10 app queries" is a guess.
- Lesson: lock_timeout turns an open-ended outage into a bounded blip of about its own length; the retry belongs after the blocker is gone.
