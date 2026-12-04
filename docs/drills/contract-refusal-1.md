# contract refusal test 1 (2026-12-04T10:18:42Z)
## expected (written before the run): replicas run v3, no backup, no approval -> [1/3] REFUSED for ssf-app1 and ssf-app2, [2/3] REFUSED, [3/3] REFUSED, last line 'REFUSED, 4 guard(s) failed. Nothing was changed.', exit code 1, full_name column still present
## actual
contract: checking guards for V9__drop_full_name (drops customers.full_name)
REFUSED [1/3] ssf-app1 runs ssf-app:v3, not ssf-app:v4
REFUSED [1/3] ssf-app2 runs ssf-app:v3, not ssf-app:v4
REFUSED [2/3] no pg_dump backup found (run: ssf backup)
REFUSED [3/3] approval file missing (run: ssf approve)
contract: REFUSED, 4 guard(s) failed. Nothing was changed.
exit_code=1
full_name column present: 1
| Versioned | 6       | set name not null         | SQL  | 2026-12-04 05:45:14 | Success | No       |
| Versioned | 7       | concurrent email index    | SQL  | 2026-12-04 05:52:02 | Success | No       |
| Versioned | 8       | full name nullable        | SQL  |                     | Pending | No       |
| Versioned | 9       | drop full name            | SQL  |                     | Pending | No       |
+-----------+---------+---------------------------+------+---------------------+---------+----------+

