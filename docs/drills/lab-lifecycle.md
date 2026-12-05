# SSF-11 lab lifecycle: ssf down, ssf up, ssf plan, cleanup.sh (list mode) (2026-12-05T06:57:43Z)
## expected (written before the run)
- after ssf down: 0 containers named ssf-*, no volume ssf-pgdata, no network ssf-net; the list of other containers (other projects) is identical before and after
- after ssf up: 2000000 rows, both replicas on ssf-app:v1, proxy health 200, POST through the proxy 201
- ssf plan: 7 pending migrations (V3 to V9) and squawk 'Found 0 issues' (prediction)
- ./cleanup.sh without --yes removes nothing and lists only ssf- names
- ssf rollback is only an alias for ssf switch off and is not run here
## actual
other (non ssf-) containers before: 9
-- ssf down
 Container ssf-db Stopped 
 Container ssf-db Removing 
 Container ssf-db Removed 
 Network ssf-net Removing 
 Volume ssf-pgdata Removing 
 Network ssf-net Removed 
 Volume ssf-pgdata Removed 
lab removed: ssf- containers, network ssf-net and volume ssf-pgdata (images and backups/ are kept; use ./cleanup.sh for those)
PASS  ssf- containers left after down (got 0)
PASS  volume ssf-pgdata left (got 0)
PASS  network ssf-net left (got 0)
PASS  other containers unchanged (got same)
-- ssf up
 Container ssf-proxy Healthy 
 Container ssf-db Healthy 
 Container ssf-app1 Healthy 
 Container ssf-app2 Healthy 
Successfully applied 2 migrations to schema "public", now at version v2 (execution time 00:10.775s)
lab is up at baseline: V1+V2, 2,000,000 rows, app v1 on both replicas, proxy on http://localhost:24080
ssf up took 28s
PASS  rows after up (got 2000000)
PASS  app1 image (got ssf-app:v1)
PASS  app2 image (got ssf-app:v1)
PASS  proxy health (got 200)
PASS  POST through proxy (got 201)
-- ssf plan
plan: current schema version V2; pending migrations:
  V3__add_name_columns.sql
  V4__add_name_checks_not_valid.sql
  V5__validate_name_checks.sql
  V6__set_name_not_null.sql
  V7__concurrent_email_index.sql
  V8__full_name_nullable.sql
  V9__drop_full_name.sql
plan: squawk lint of the pending files

Found 0 issues in 7 files 🎉
PASS  pending migrations listed (got 7)
PASS  squawk result (got Found 0 issues in 7 files)
-- ./cleanup.sh (read-only)
== containers (ssf-*):
ssf-proxy
ssf-app1
ssf-app2
ssf-db
== network:
ssf-net
== volume:
ssf-pgdata
== images (ssf-app:v1..v4):
ssf-app:v4
ssf-app:v3
ssf-app:v2
ssf-app:v1
== NOT handled here: pulled images (postgres, flyway, nginx, k6), ~/shift-safe, the downloaded ZIP. Check those by hand.
READ-ONLY: nothing was removed. Run ./cleanup.sh --yes to delete the items above.
exit_code=0
PASS  containers after read-only cleanup (got 4)
PASS  non ssf- names in the container list (got 0)
## result: fails=0
