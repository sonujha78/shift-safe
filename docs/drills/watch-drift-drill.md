# SSF-9 drill: ssf watch and ssf drift detect real problems (2026-12-04T10:54:10Z)
## expected (written before the run)
- W: ssf watch, 8s after one session takes an ACCESS EXCLUSIVE lock for 20s and a second session waits on it: the lock holder is listed under transactions older than 5 seconds (xact_age about 8s), the waiter is listed under queries waiting on locks with blocked_by = the holder's pid, and max_lock_wait_s is at least 5
- D: after a manual CREATE INDEX in the live database ssf drift prints DRIFT FOUND, exit code 1, and the diff contains '+CREATE INDEX idx_manual_drift_probe ON public.customers USING btree (created_at);'. After dropping that index ssf drift prints NO DRIFT, exit code 0
## actual
-- W: setup (throwaway table ssf_ops.watch_probe)
NOTICE:  schema "ssf_ops" already exists, skipping
-- W: holder pid for reference: 77402
=== ssf watch 10:54:18 ===
-- transactions older than 5 seconds
  pid  | app  | state  | xact_age |                            query                             
-------+------+--------+----------+--------------------------------------------------------------
 77402 | psql | active | 00:00:08 | BEGIN; LOCK TABLE ssf_ops.watch_probe IN ACCESS EXCLUSIVE MO
 77410 | psql | active | 00:00:07 | SELECT count(*) FROM ssf_ops.watch_probe
(2 rows)

-- queries waiting on locks
 waiter | waited_s | lock_type | blocked_by |                  query                   
--------+----------+-----------+------------+------------------------------------------
  77410 |      7.1 | relation  | {77402}    | SELECT count(*) FROM ssf_ops.watch_probe
(1 row)

-- max lock wait
 max_lock_wait_s | waiting 
-----------------+---------
             7.1 |       1
(1 row)

-- W: waiting for the lock to be released (14s)
probe table dropped
-- D: manual change in the live database
created idx_manual_drift_probe by hand
drift: building scratch database from migrations/ (V3, backfill, rest) ...
drift: schema-only dumps: from-migrations 45 lines, live 46 lines (comments stripped, schema ssf_ops excluded)
drift: DRIFT FOUND ('-' only in migrations, '+' only in the live database):
--- from-migrations
+++ live-database
@@ -43,3 +43,4 @@
     ADD CONSTRAINT flyway_schema_history_pk PRIMARY KEY (installed_rank);
 CREATE INDEX flyway_schema_history_s_idx ON public.flyway_schema_history USING btree (success);
 CREATE INDEX idx_customers_lower_email ON public.customers USING btree (lower(email));
+CREATE INDEX idx_manual_drift_probe ON public.customers USING btree (created_at);
exit_code=1
dropped idx_manual_drift_probe
drift: building scratch database from migrations/ (V3, backfill, rest) ...
drift: schema-only dumps: from-migrations 45 lines, live 45 lines (comments stripped, schema ssf_ops excluded)
drift: NO DRIFT, live schema matches migrations
exit_code=0
drift containers cleaned up
