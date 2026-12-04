#!/usr/bin/env bash
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SSF="$ROOT/ssf/ssf"
psqlx() { docker exec ssf-db psql -U ssf -d ssf -tAc "$1"; }

echo "# SSF-9 drill: ssf watch and ssf drift detect real problems ($(date -u +%FT%TZ))"
echo "## expected (written before the run)"
echo "- W: ssf watch, 8s after one session takes an ACCESS EXCLUSIVE lock for 20s and a second session waits on it: the lock holder is listed under transactions older than 5 seconds (xact_age about 8s), the waiter is listed under queries waiting on locks with blocked_by = the holder's pid, and max_lock_wait_s is at least 5"
echo "- D: after a manual CREATE INDEX in the live database ssf drift prints DRIFT FOUND, exit code 1, and the diff contains '+CREATE INDEX idx_manual_drift_probe ON public.customers USING btree (created_at);'. After dropping that index ssf drift prints NO DRIFT, exit code 0"
echo "## actual"

echo "-- W: setup (throwaway table ssf_ops.watch_probe)"
psqlx "CREATE SCHEMA IF NOT EXISTS ssf_ops; CREATE TABLE IF NOT EXISTS ssf_ops.watch_probe(id int)" >/dev/null
docker exec -d ssf-db psql -U ssf -d ssf -c "BEGIN; LOCK TABLE ssf_ops.watch_probe IN ACCESS EXCLUSIVE MODE; SELECT pg_sleep(20); COMMIT;"
sleep 1
docker exec -d ssf-db psql -U ssf -d ssf -c "SELECT count(*) FROM ssf_ops.watch_probe"
sleep 7
echo "-- W: holder pid for reference: $(psqlx "SELECT pid FROM pg_stat_activity WHERE query LIKE '%pg_sleep(20)%' AND pid <> pg_backend_pid() LIMIT 1")"
"$SSF" watch
echo "-- W: waiting for the lock to be released (14s)"
sleep 14
psqlx "DROP TABLE IF EXISTS ssf_ops.watch_probe" >/dev/null && echo "probe table dropped"

echo "-- D: manual change in the live database"
psqlx "CREATE INDEX idx_manual_drift_probe ON customers (created_at)" >/dev/null && echo "created idx_manual_drift_probe by hand"
"$SSF" drift; echo "exit_code=$?"
psqlx "DROP INDEX idx_manual_drift_probe" >/dev/null && echo "dropped idx_manual_drift_probe"
"$SSF" drift; echo "exit_code=$?"
docker ps -a --format '{{.Names}}' | grep -E 'ssf-drift' || echo "drift containers cleaned up"
