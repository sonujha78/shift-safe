# SSF-8 contract drill (2026-12-04T10:20:44Z)
## expected (written before the run)
- switch on: check 0, then both replicas restart with read_new=true; V8 applies in well under 1s (a guess); roll v4: both replicas report version v4
- step 4 (contract right after the roll): 4 guards fail, [1/3] REFUSED for both replicas because of the 600s bake window, [2/3] no backup, [3/3] no approval; exit 1
- step 6 (fresh backup, no approval): only [3/3] REFUSED, exit 1
- step 7 (backup aged 20 minutes with touch -d, simulated): [2/3] REFUSED as too old and [3/3] REFUSED, exit 1
- step 8 (new backup + approval): all guards OK, V9 Success, full_name column present = 0
- after contract: GET and POST through the proxy work, new row has first_name and last_name, both replicas still healthy
- k6 900s over the whole sequence: 0 failed requests, p95 < 300 ms; lock_waiters: I expect none or very few; any non-zero sample is recorded
## actual
[10:20:54] 1. switch on
consistency check: rows where full_name differs from first_name + ' ' + last_name = 0
switch: READ_NEW=true (rolling restart, one replica at a time)
roll: ssf-app1 -> ssf-app:v3 (app2 stays on ssf-app:v3)
roll: ssf-app2 -> ssf-app:v3
health app1: {"status":"ok","version":"v3","read_new":true}
health app2: {"status":"ok","version":"v3","read_new":true}
[10:21:11] 2. V8 (full_name nullable)
Migrating schema "public" to version "8 - full name nullable"
Successfully applied 1 migration to schema "public", now at version v8 (execution time 00:00.012s)
[10:21:12] 3. roll to v4
roll: ssf-app1 -> ssf-app:v4 (app2 stays on ssf-app:v3)
roll: ssf-app2 -> ssf-app:v4
health app1: {"status":"ok","version":"v4","read_new":true}
health app2: {"status":"ok","version":"v4","read_new":true}
[10:21:28] 4. contract right after the roll (bake window not over)
contract: checking guards for V9__drop_full_name (drops customers.full_name)
REFUSED [1/3] ssf-app1 has run v4 for 15s, the bake window is 600s
REFUSED [1/3] ssf-app2 has run v4 for 6s, the bake window is 600s
REFUSED [2/3] no pg_dump backup found (run: ssf backup)
REFUSED [3/3] approval file missing (run: ssf approve)
contract: REFUSED, 4 guard(s) failed. Nothing was changed.
exit_code=1
[10:21:28] 5. waiting 620s for the 600s bake window
[10:31:48] 6. fresh backup, no approval
backup: /home/sonu/shift-safe/backups/ssf-20261204T103148Z.dump (37M, 3s)
contract: checking guards for V9__drop_full_name (drops customers.full_name)
OK      [1/3] ssf-app1 on v4 for 638s (bake window 600s)
OK      [1/3] ssf-app2 on v4 for 629s (bake window 600s)
OK      [2/3] backup 0s old: ssf-20261204T103148Z.dump
REFUSED [3/3] approval file missing (run: ssf approve)
contract: REFUSED, 1 guard(s) failed. Nothing was changed.
exit_code=1
[10:31:51] 7. same backup aged with touch -d '20 minutes ago' (simulated stale backup)
contract: checking guards for V9__drop_full_name (drops customers.full_name)
OK      [1/3] ssf-app1 on v4 for 638s (bake window 600s)
OK      [1/3] ssf-app2 on v4 for 629s (bake window 600s)
REFUSED [2/3] newest backup is 1200s old, limit is 900s (run: ssf backup)
REFUSED [3/3] approval file missing (run: ssf approve)
contract: REFUSED, 2 guard(s) failed. Nothing was changed.
exit_code=1
[10:31:51] 8. new backup + approval, then contract
backup: /home/sonu/shift-safe/backups/ssf-20261204T103151Z.dump (37M, 3s)
approval written: approvals/contract-V9.approved
contract: checking guards for V9__drop_full_name (drops customers.full_name)
OK      [1/3] ssf-app1 on v4 for 641s (bake window 600s)
OK      [1/3] ssf-app2 on v4 for 632s (bake window 600s)
OK      [2/3] backup 0s old: ssf-20261204T103151Z.dump
OK      [3/3] approval file present
contract: all guards passed, applying V9
Flyway OSS Edition 13.13.0 by Redgate

See release notes here: https://help.red-gate.com/help/flyway-cli13/help_13.aspx?topic=release-notes-and-older-versions/release-notes-for-flyway-engine
Environment: default
Database: jdbc:postgresql:******** (PostgreSQL 16.15)
Successfully validated 9 migrations (execution time 00:00.032s)
Current version of schema "public": 8
Migrating schema "public" to version "9 - drop full name"
Successfully applied 1 migration to schema "public", now at version v9 (execution time 00:00.007s)
full_name column present after contract: 0
exit_code=0
[10:31:56] 9. checks after contract
full_name column present: 0
consistency check: full_name column is gone (contract done), nothing to compare
| Versioned | 7       | concurrent email index    | SQL  | 2026-12-04 05:52:02 | Success | No       |
| Versioned | 8       | full name nullable        | SQL  | 2026-12-04 10:21:12 | Success | No       |
| Versioned | 9       | drop full name            | SQL  | 2026-12-04 10:31:55 | Success | No       |
health app1: {"status":"ok","version":"v4","read_new":true}
health app2: {"status":"ok","version":"v4","read_new":true}
GET new row: {"id":2083358,"full_name":"After Contract","email":"after-contract@example.com","created_at":"2026-12-04T10:31:58.011533+00:00"}
row in db (id|first|last): 2083358|After|Contract
[10:31:58] waiting for k6 to finish
-- k6
    ✓ 'p(95)<300' p(95)=10.49ms
    ✓ 'rate==0' rate=0.00%
    checks_failed......: 0.00%   0 out of 216712
    ✓ get 200
    ✓ post 201
    http_req_duration..............: avg=5.6ms    min=1.04ms  med=4.74ms   max=1.07s p(90)=8.77ms   p(95)=10.49ms 
    http_req_failed................: 0.00%  0 out of 216712
    http_reqs......................: 216712 240.764742/s
default ✓ [ 100% ] 20 VUs  15m0s
-- lock_waiters samples (value: count)
   1518 lock_waiters=0
non-zero samples saved: 0 lines
-- peak connections: 15
-- backups (not committed): 2 files, 74M total
