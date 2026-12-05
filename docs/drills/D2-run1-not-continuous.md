# D2 full safe sequence under continuous load (2026-12-05T05:43:22Z)
## expected (written before the run)
- every phase: 0 failed requests and p95 < 300 ms (project doc). Phases: baseline v1, V3 expand, roll v2, backfill, roll v3, switch on, constraints and index (V4 to V7), V8 + roll v4, 10 minute bake, contract (V9).
- backfill with the real settings (batch 5000, pause 200 ms) takes roughly 5 to 6 minutes (SSF-5 took 294.8s); a guess.
- phases with replica restarts may show a max latency around 1s (seen in the 3 earlier runs with restarts; correlation only).
- at the end: full_name column gone, ssf check says nothing to compare, ssf drift says NO DRIFT.
- the contract guard refusals were already shown in SSF-8 and D9; here only the success path is run.
## actual
-- reset: database ssf inside ssf-db only (backups/, volume, network, images untouched)
DROP DATABASE
CREATE DATABASE
Successfully applied 2 migrations to schema "public", now at version v2 (execution time 00:10.827s)
 Container ssf-db Healthy 
 Container ssf-app2 Healthy 
 Container ssf-app1 Healthy 
lab state: rows=2000000, apps: ssf-app:v1 / ssf-app:v1
  health app1: {"status":"ok","version":"v1"}  app2: {"status":"ok","version":"v1"}
[05:43:46] == P0 baseline v1
[05:44:46] == P1 expand V3
Successfully applied 1 migration to schema "public", now at version v3 (execution time 00:00.030s)
[05:45:06] == P2 roll v2
roll: ssf-app1 -> ssf-app:v2 (app2 stays on ssf-app:v1)
roll: ssf-app2 -> ssf-app:v2
  health app1: {"status":"ok","version":"v2"}  app2: {"status":"ok","version":"v2"}
[05:45:39] == P3 backfill (5000/200ms)
05:45:41 START job=split_full_name resume_from_id=0 rows_done_so_far=0 max_id=2005915 batch=5000 pause_ms=200
06:08:47 FINISHED job=split_full_name batches=6581 pauses=0 elapsed=1385.9s
  PAUSED/ABORTED lines: 0
[06:08:48] == P4 roll v3 (READ_NEW=false)
roll: ssf-app1 -> ssf-app:v3 (app2 stays on ssf-app:v2)
roll: ssf-app2 -> ssf-app:v3
  health app1: {"status":"ok","version":"v3","read_new":false}  app2: {"status":"ok","version":"v3","read_new":false}
[06:09:16] == P5 switch on (READ_NEW=true)
consistency check: rows where full_name differs from first_name + ' ' + last_name = 0
switch: READ_NEW=true (rolling restart, one replica at a time)
  health app1: {"status":"ok","version":"v3","read_new":true}  app2: {"status":"ok","version":"v3","read_new":true}
[06:09:50] == P6 constraints and index
Successfully applied 1 migration to schema "public", now at version v4 (execution time 00:00.036s)
Successfully applied 1 migration to schema "public", now at version v5 (execution time 00:00.859s)
Successfully applied 1 migration to schema "public", now at version v6 (execution time 00:00.041s)
Successfully applied 1 migration to schema "public", now at version v7 (execution time 00:10.912s)
[06:10:33] == P7 V8 and roll v4
Successfully applied 1 migration to schema "public", now at version v8 (execution time 00:00.031s)
roll: ssf-app1 -> ssf-app:v4 (app2 stays on ssf-app:v3)
roll: ssf-app2 -> ssf-app:v4
  health app1: {"status":"ok","version":"v4","read_new":true}  app2: {"status":"ok","version":"v4","read_new":true}
[06:10:54] == P8 bake window (10 min)
[06:21:09] == P9 backup, approve, contract
backup: /home/sonu/shift-safe/backups/ssf-20261205T062109Z.dump (37M, 8s)
approval written: approvals/contract-V9.approved
contract: checking guards for V9__drop_full_name (drops customers.full_name)
OK      [1/3] ssf-app1 on v4 for 639s (bake window 600s)
OK      [1/3] ssf-app2 on v4 for 629s (bake window 600s)
OK      [2/3] backup 0s old: ssf-20261205T062109Z.dump
OK      [3/3] approval file present
contract: all guards passed, applying V9
Flyway OSS Edition 13.13.0 by Redgate

See release notes here: https://help.red-gate.com/help/flyway-cli13/help_13.aspx?topic=release-notes-and-older-versions/release-notes-for-flyway-engine
Environment: default
Database: jdbc:postgresql:******** (PostgreSQL 16.15)
Successfully validated 9 migrations (execution time 00:00.120s)
Current version of schema "public": 8
Migrating schema "public" to version "9 - drop full name"
Successfully applied 1 migration to schema "public", now at version v9 (execution time 00:00.030s)
full_name column present after contract: 0
  contract exit_code=0
[06:21:21] == P10 after contract
  waiting for k6 to finish
-- k6 over the whole run
    ✓ 'p(95)<300' p(95)=19.04ms
    ✓ 'rate==0' rate=0.00%
    checks_failed......: 0.00%   0 out of 341770
    ✓ get 200
    ✓ post 201
    http_req_duration..............: avg=10.12ms  min=2.88ms   med=8.68ms   max=1.08s p(90)=15.99ms  p(95)=19.04ms 
    http_req_failed................: 0.00%  0 out of 341770
    http_reqs......................: 341770 227.831457/s
default ✓ [ 100% ] 20 VUs  25m0s
-- per-phase report (from k6 JSON output)
phase                                window     reqs  failed    p95_ms    max_ms  verdict
P0 baseline v1                          60s    13580       0     19.02        96  PASS
P1 expand V3                            20s     4514       0     20.05        61  PASS
P2 roll v2                              33s     6970       0     24.97      1086  PASS
P3 backfill (5000/200ms)              1389s   316706       0     18.90       108  PASS
P4 roll v3 (READ_NEW=false)             28s        0       0       nan       nan  FAIL
P5 switch on (READ_NEW=true)            34s        0       0       nan       nan  FAIL
P6 constraints and index                43s        0       0       nan       nan  FAIL
P7 V8 and roll v4                       21s        0       0       nan       nan  FAIL
P8 bake window (10 min)                615s        0       0       nan       nan  FAIL
P9 backup, approve, contract            12s        0       0       nan       nan  FAIL
P10 after contract                    -754s        0       0       nan       nan  FAIL
ALL PHASES PASS: False
-- lock_waiters samples (value: count)
   3158 lock_waiters=0
-- peak connections: 16
-- end state
consistency check: full_name column is gone (contract done), nothing to compare
full_name column present: 0
rows: 2079099, first/last NULL: 0
| Versioned | 1       | create customers          | SQL  | 2026-12-05 05:43:26 | Success | No       |
| Versioned | 2       | seed customers            | SQL  | 2026-12-05 05:43:26 | Success | No       |
| Versioned | 3       | add name columns          | SQL  | 2026-12-05 05:44:50 | Success | No       |
| Versioned | 4       | add name checks not valid | SQL  | 2026-12-05 06:09:53 | Success | No       |
| Versioned | 5       | validate name checks      | SQL  | 2026-12-05 06:10:01 | Success | No       |
| Versioned | 6       | set name not null         | SQL  | 2026-12-05 06:10:10 | Success | No       |
| Versioned | 7       | concurrent email index    | SQL  | 2026-12-05 06:10:28 | Success | No       |
| Versioned | 8       | full name nullable        | SQL  | 2026-12-05 06:10:36 | Success | No       |
| Versioned | 9       | drop full name            | SQL  | 2026-12-05 06:21:20 | Success | No       |
  health app1: {"status":"ok","version":"v4","read_new":true}  app2: {"status":"ok","version":"v4","read_new":true}
-- ssf drift
drift: building scratch database from migrations/ (V3, backfill, rest) ...
drift: schema-only dumps: from-migrations 45 lines, live 45 lines (comments stripped, schema ssf_ops excluded)
drift: NO DRIFT, live schema matches migrations
drift exit_code=0

## summary (written after the run): this run does NOT prove D2
- Whole run: 341770 requests, 0 failed, p95 19.04 ms, max 1.08 s. Per phase with data: P0 13580 requests p95 19.02 ms, P1 4514 p95 20.05, P2 (roll v2) 6970 p95 24.97 max 1086 ms, P3 (backfill) 316706 p95 18.90.
- P4 to P10 (roll v3, switch on, V4 to V7, V8 + roll v4, 10 minute bake, contract) show 0 requests in the per-phase report: they ran WITHOUT load. The report printed FAIL for them; that really means no data (fixed in run 2), not failed requests.
- Cause: backfill took 1385.9s (my guess was 5 to 6 minutes, wrong) in 6581 batches (about 401 expected for 2M rows) and FINISHED at 06:08:47, right when the 1500s k6 run ended. My reading: the loop never finishes while new rows keep arriving; each batch only picks up the few rows inserted in the last 200 ms. SSF-5 shows the same pattern (FINISHED at the end of its 300s k6 run). In SSF-5 I called the extra batches "wasteful"; that was wrong, the backfill cannot finish under continuous writes.
- Valid in this run: end state (full_name gone, rows 2079099 with first/last NULL 0, V1 to V9 success, replicas on v4, ssf drift NO DRIFT), contract guards OK with a 37M backup in 8s and V9 in 0.030s, lock_waiters 0 in 3158 samples, peak connections 16.
- Slower than the earlier loaded runs, cause not investigated: V2 seed 10.8s (6.9s in SSF-2), V5 0.859s (0.339s), V7 10.9s (3.6s; this one ran without load).
- Fix for run 2: backfill stops at the max id seen at START. Files of this run: docs/results/run1-d2-*.
