# SSF-9 baseline: ssf watch and ssf drift on an idle system (2026-12-04T10:50:11Z)
## expected (written before the run)
- ssf watch: 0 rows in all three sections, max_lock_wait_s = 0, waiting = 0
- ssf drift: NO DRIFT, exit code 0 (this is a prediction; any real difference is recorded below)
## actual
-- ssf watch
=== ssf watch 10:50:11 ===
-- transactions older than 5 seconds
 pid | app | state | xact_age | query 
-----+-----+-------+----------+-------
(0 rows)

-- queries waiting on locks
 waiter | waited_s | lock_type | blocked_by | query 
--------+----------+-----------+------------+-------
(0 rows)

-- max lock wait
 max_lock_wait_s | waiting 
-----------------+---------
               0 |       0
(1 row)

-- ssf drift
drift: building scratch database from migrations/ (all versions) ...
drift: scratch migrate FAILED
Location   : /flyway/migrations/V5__validate_name_checks.sql (/flyway/migrations/V5__validate_name_checks.sql)
Line       : 5
Statement  : Run Flyway with -X option to see the actual statement causing the problem

Caused by: org.postgresql.util.PSQLException: ERROR: check constraint "customers_first_name_not_null" of relation "customers" is violated by some row
Run with -X to see debug output.
exit_code=2
drift containers cleaned up
