#!/usr/bin/env bash
# Pause test for the backfill. Throwaway table ssf_ops.pause_probe and throwaway job pause_test.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
psqlx() { docker exec ssf-db psql -U ssf -d ssf "$@"; }
bf() {
  docker rm -f ssf-backfill-pausetest >/dev/null 2>&1
  docker run -d --name ssf-backfill-pausetest --network ssf-net \
    -v "$ROOT/ssf/backfill.py:/backfill.py:ro" \
    -e DATABASE_URL="postgresql://ssf:ssf_lab_pw@ssf-db:5432/ssf" -e BACKFILL_JOB=pause_test "$@" \
    ssf-app:v2 python /backfill.py >/dev/null
}
cleanup() {
  docker rm -f ssf-backfill-pausetest >/dev/null 2>&1
  psqlx -qc "DROP TABLE IF EXISTS ssf_ops.pause_probe; DELETE FROM ssf_ops.backfill_checkpoint WHERE job='pause_test';" >/dev/null 2>&1
}
trap cleanup EXIT

echo "# Backfill pause test ($(date -u +%FT%TZ))"
echo "## expected (written before the run)"
echo "- T1: with a session waiting on a lock, the backfill logs 'PAUSED: lock waiters=1'; after the lock is released (about 12s) it logs batch= lines again"
echo "- T2: with BACKFILL_MAX_CONN=1 it logs 'PAUSED: connections=N (limit 1)'"
echo "## actual"
psqlx -qc "CREATE TABLE IF NOT EXISTS ssf_ops.pause_probe(id int)"

echo "-- T1: lock holder (12s) + one waiter, then backfill with default limits"
docker exec -d ssf-db psql -U ssf -d ssf -c "BEGIN; LOCK TABLE ssf_ops.pause_probe IN ACCESS EXCLUSIVE MODE; SELECT pg_sleep(12); COMMIT;"
sleep 1
docker exec -d ssf-db psql -U ssf -d ssf -c "SELECT count(*) FROM ssf_ops.pause_probe"
sleep 1
bf
sleep 8
echo "[while lock is held]"
docker logs ssf-backfill-pausetest 2>&1 | grep -E "START|PAUSED|batch=" | head -5
sleep 8
echo "[after lock released]"
docker logs ssf-backfill-pausetest 2>&1 | grep -E "batch=" | head -2

echo "-- T2: connection limit 1"
bf -e BACKFILL_MAX_CONN=1
sleep 5
docker logs ssf-backfill-pausetest 2>&1 | grep -E "START|PAUSED" | head -4
echo "## done"
