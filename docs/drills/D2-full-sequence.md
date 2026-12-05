# D2 full safe sequence under continuous load, run 2 after the backfill fix (2026-12-05T06:32:13Z)
## expected (written before the run)
- every phase: 0 failed requests and p95 < 300 ms (project doc). Phases: baseline v1, V3 expand, roll v2, backfill, roll v3, switch on, constraints and index (V4 to V7), V8 + roll v4, 10 minute bake, contract (V9).
- backfill (batch 5000, pause 200 ms) now stops at the max id seen at START, so it finishes by itself under load: about 401 batches at about 5 batches/s = 80 to 100 s (estimate from the rate in the SSF-5 log). Run 1 took 1385.9s because it could not finish under writes.
- every phase has requests (no NO DATA), the whole sequence takes about 17 minutes, and k6 (1200s) is still running when the contract finishes.
- phases with replica restarts may show a max latency around 1s (seen in the 3 earlier runs with restarts; correlation only).
- at the end: full_name column gone, ssf check says nothing to compare, ssf drift says NO DRIFT.
- the contract guard refusals were already shown in SSF-8 and D9; here only the success path is run.
## actual
-- reset: database ssf inside ssf-db only (backups/, volume, network, images untouched)
DROP DATABASE
CREATE DATABASE
Successfully applied 2 migrations to schema "public", now at version v2 (execution time 00:10.739s)
 Container ssf-proxy Healthy 
 Container ssf-app1 Healthy 
 Container ssf-app2 Healthy 
lab state: rows=2000000, apps: ssf-app:v1 / ssf-app:v1
  health app1: {"status":"ok","version":"v1"}  app2: {"status":"ok","version":"v1"}
[06:32:37] == P0 baseline v1
[06:33:37] == P1 expand V3
Successfully applied 1 migration to schema "public", now at version v3 (execution time 00:00.023s)
[06:33:56] == P2 roll v2
roll: ssf-app1 -> ssf-app:v2 (app2 stays on ssf-app:v1)
roll: ssf-app2 -> ssf-app:v2
  health app1: {"status":"ok","version":"v2"}  app2: {"status":"ok","version":"v2"}
[06:34:29] == P3 backfill (5000/200ms)
06:34:31 START job=split_full_name resume_from_id=0 rows_done_so_far=0 max_id=2005891 batch=5000 pause_ms=200
06:36:32 FINISHED job=split_full_name batches=402 pauses=0 elapsed=120.3s
  PAUSED/ABORTED lines: 0
[06:36:32] == P4 roll v3 (READ_NEW=false)
roll: ssf-app1 -> ssf-app:v3 (app2 stays on ssf-app:v2)
roll: ssf-app2 -> ssf-app:v3
  health app1: {"status":"ok","version":"v3","read_new":false}  app2: {"status":"ok","version":"v3","read_new":false}
[06:37:00] == P5 switch on (READ_NEW=true)
consistency check: rows where full_name differs from first_name + ' ' + last_name = 0
switch: READ_NEW=true (rolling restart, one replica at a time)
  health app1: {"status":"ok","version":"v3","read_new":true}  app2: {"status":"ok","version":"v3","read_new":true}
[06:37:34] == P6 constraints and index
Successfully applied 1 migration to schema "public", now at version v4 (execution time 00:00.036s)
Successfully applied 1 migration to schema "public", now at version v5 (execution time 00:01.058s)
Successfully applied 1 migration to schema "public", now at version v6 (execution time 00:00.028s)
Successfully applied 1 migration to schema "public", now at version v7 (execution time 00:14.191s)
[06:38:22] == P7 V8 and roll v4
Successfully applied 1 migration to schema "public", now at version v8 (execution time 00:00.027s)
roll: ssf-app1 -> ssf-app:v4 (app2 stays on ssf-app:v3)
roll: ssf-app2 -> ssf-app:v4
  health app1: {"status":"ok","version":"v4","read_new":true}  app2: {"status":"ok","version":"v4","read_new":true}
[06:38:45] == P8 bake window (10 min)
[06:49:00] == P9 backup, approve, contract
backup: /home/sonu/shift-safe/backups/ssf-20261205T064900Z.dump (37M, 10s)
approval written: approvals/contract-V9.approved
contract: checking guards for V9__drop_full_name (drops customers.full_name)
OK      [1/3] ssf-app1 on v4 for 642s (bake window 600s)
OK      [1/3] ssf-app2 on v4 for 632s (bake window 600s)
OK      [2/3] backup 0s old: ssf-20261205T064900Z.dump
OK      [3/3] approval file present
contract: all guards passed, applying V9
Flyway OSS Edition 13.13.0 by Redgate

See release notes here: https://help.red-gate.com/help/flyway-cli13/help_13.aspx?topic=release-notes-and-older-versions/release-notes-for-flyway-engine
Environment: default
Database: jdbc:postgresql:******** (PostgreSQL 16.15)
Successfully validated 9 migrations (execution time 00:00.110s)
Current version of schema "public": 8
Migrating schema "public" to version "9 - drop full name"
Successfully applied 1 migration to schema "public", now at version v9 (execution time 00:00.043s)
full_name column present after contract: 0
  contract exit_code=0
[06:49:15] == P10 after contract
  k6 still running at the end of the sequence: yes
  waiting for k6 to finish
-- k6 over the whole run
    ✓ 'p(95)<300' p(95)=21.01ms
    ✓ 'rate==0' rate=0.00%
    checks_failed......: 0.00%   0 out of 269768
    ✓ get 200
    ✓ post 201
    http_req_duration..............: avg=11.23ms  min=3.07ms   med=9.09ms   max=1.11s p(90)=17.41ms  p(95)=21.01ms 
    http_req_failed................: 0.00%  0 out of 269768
    http_reqs......................: 269768 224.786082/s
default ✓ [ 100% ] 20 VUs  20m0s
-- per-phase report (from k6 JSON output)
phase                                window     reqs  failed    p95_ms    max_ms  verdict
P0 baseline v1                          60s    13640       0     18.73        81  PASS
P1 expand V3                            19s     4402       0     23.99        76  PASS
P2 roll v2                              33s     6919       0     25.82      1098  PASS
P3 backfill (5000/200ms)               123s    27933       0     19.37        81  PASS
P4 roll v3 (READ_NEW=false)             28s     5911       0     26.89      1093  PASS
P5 switch on (READ_NEW=true)            34s     7304       0     25.81      1094  PASS
P6 constraints and index                48s    10963       0     22.52        70  PASS
P7 V8 and roll v4                       22s     4541       0     27.29      1115  PASS
P8 bake window (10 min)                615s   139251       0     20.39       153  PASS
P9 backup, approve, contract            15s     3449       0     23.95        69  PASS
P10 after contract                     202s    45455       0     21.31        91  PASS
ALL PHASES PASS: True
-- lock_waiters samples (value: count)
   1644 lock_waiters=0
-- peak connections: 16
-- end state
consistency check: full_name column is gone (contract done), nothing to compare
full_name column present: 0
rows: 2062288, first/last NULL: 0
| Versioned | 1       | create customers          | SQL  | 2026-12-05 06:32:16 | Success | No       |
| Versioned | 2       | seed customers            | SQL  | 2026-12-05 06:32:16 | Success | No       |
| Versioned | 3       | add name columns          | SQL  | 2026-12-05 06:33:41 | Success | No       |
| Versioned | 4       | add name checks not valid | SQL  | 2026-12-05 06:37:38 | Success | No       |
| Versioned | 5       | validate name checks      | SQL  | 2026-12-05 06:37:46 | Success | No       |
| Versioned | 6       | set name not null         | SQL  | 2026-12-05 06:37:56 | Success | No       |
| Versioned | 7       | concurrent email index    | SQL  | 2026-12-05 06:38:18 | Success | No       |
| Versioned | 8       | full name nullable        | SQL  | 2026-12-05 06:38:26 | Success | No       |
| Versioned | 9       | drop full name            | SQL  | 2026-12-05 06:49:14 | Success | No       |
  health app1: {"status":"ok","version":"v4","read_new":true}  app2: {"status":"ok","version":"v4","read_new":true}
-- ssf drift
drift: building scratch database from migrations/ (V3, backfill, rest) ...
drift: schema-only dumps: from-migrations 45 lines, live 45 lines (comments stripped, schema ssf_ops excluded)
drift: NO DRIFT, live schema matches migrations
drift exit_code=0

## result summary (written after the run; this is run 2, run 1 is docs/drills/D2-run1-not-continuous.md)
- Whole run: 269768 requests, 0 failed, p95 21.01 ms, max 1.11 s; k6 (1200s) was still running when the contract finished. All 11 phases have requests, 0 failed, p95 between 18.73 ms (baseline) and 27.29 ms (V8 + roll v4): ALL PHASES PASS.
- Backfill: 402 batches, 0 pauses, finished by itself under load in 120.3s (my estimate was 80 to 100s, so it was a bit slower).
- Contract: all three guards OK, 37M backup in 10s, V9 in 0.043s. End state: full_name gone, 2,062,288 rows with 0 NULL first/last, V1 to V9 Success, replicas on v4, ssf drift NO DRIFT.
- lock_waiters 0 in all 1644 samples, peak connections 16.
- Max latency: phases with replica restarts (P2 roll v2, P4 roll v3, P5 switch on, P7 roll v4) show 1093 to 1115 ms; every other phase 153 ms or less. Cause not investigated.
- p95 here (18 to 27 ms) is higher than in the earlier loaded runs (about 10 to 11 ms), baseline included (18.73 ms). Cause not investigated.
- V7 (concurrent index) took 14.191s under load, inside the 60s statement_timeout; V5 1.058s; V2 seed 10.739s.
- Contract guard refusals were not repeated here (SSF-8 and D9 cover them).
