# D9 contract without fresh backup, then restore drill (2026-12-04T11:09:22Z)
## expected (written before the run)
- A: ssf contract: [2/3] REFUSED (newest backup older than 900s), [1/3] OK for both replicas (v4 for more than 600s) and [3/3] OK (approval file still present), exit 1, 'Nothing was changed'. V9 is already applied from SSF-8, so this only tests the backup guard.
- B: restoring the pre-contract dump into a sandbox takes about 5 to 10 s (guess based on D1: a 27M dump restored in 5s). The restored table has the full_name column. Some rows have full_name NULL, because app v4 never wrote it for rows created after the roll and before the dump. After a simulated accidental DROP COLUMN in the sandbox the column is gone; after drop database + restore it is back.
- B: live db has more rows than the dump (rows created after the backup would be lost by a restore over live).
## actual
dump used: ssf-20261204T103151Z.dump, 37M
-- A: ssf contract with only stale backups
newest backup age: 2248s
contract: checking guards for V9__drop_full_name (drops customers.full_name)
OK      [1/3] ssf-app1 on v4 for 2889s (bake window 600s)
OK      [1/3] ssf-app2 on v4 for 2880s (bake window 600s)
REFUSED [2/3] newest backup is 2248s old, limit is 900s (run: ssf backup)
OK      [3/3] approval file present
contract: REFUSED, 1 guard(s) failed. Nothing was changed.
exit_code=1
| Versioned | 9       | drop full name            | SQL  | 2026-12-04 10:31:55 | Success | No       |
-- B: restore drill in sandbox
1) restore of the pre-contract dump:
  pg_restore exit code 0, time 5.89s, log lines: 0
  rows: 2082975
  full_name column present: 1
  rows with full_name NULL: 35435
  rows with full_name set that differ from first/last: 0
  live db rows right now (for comparison): 2095940
2) simulate the accident: DROP COLUMN full_name in the sandbox
  rows: 2082975
  full_name column present: 0
3) recover: drop the sandbox database, create it again, restore from the dump
  database recreated in 0.18s
  pg_restore exit code 0, time 5.45s, log lines: 0
  rows: 2082975
  full_name column present: 1
  total recovery time (drop db + create + restore): 5.86s

## result summary (written after the run)
- A (expected, matched): `ssf contract` refused on [2/3] only: newest backup 2248s old, limit 900s. [1/3] OK (replicas on v4 for 2889s and 2880s), [3/3] OK. Exit 1, nothing changed; the V9 history row (installed 2026-12-04 10:31:55) was unchanged.
- B restore time: pg_restore of the 37M pre-contract dump took 5.89s (exit 0). Recovery after the simulated accident (drop database, create it, restore) took 0.18s + 5.45s = 5.86s in total. My guess of 5 to 10s was right.
- After restore: 2,082,975 rows and the full_name column present; after DROP COLUMN the column was absent (0); after recovery present again (1).
- 35,435 restored rows have full_name NULL (rows written by app v4, which never writes full_name, before the dump was taken: my explanation). Rows where full_name is set and differs from first/last: 0.
- The live db had 2,095,940 rows, 12,965 more than the dump. A restore over live would lose them (my reading: they were written after the dump; not checked in the sandbox).
- Limits: restore into an empty sandbox database with no traffic and a 37M dump. Restoring over the live lab, stopping the apps first, and whether `ssf migrate` then shows V9 pending were not tested.
