#!/usr/bin/env bash
# D3: docker kill the backfill in the middle of a batch, then restart. SANDBOX only (ssf-sbx-*), live lab untouched.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SB_DB=ssf-sbx-db; SB_BF=ssf-sbx-backfill
FLYWAY_IMAGE="${SSF_FLYWAY_IMAGE:-flyway/flyway:13.13.0}"
BATCH="${D3_BATCH_SIZE:-250000}"
TMP=$(mktemp -d)
cleanup() { docker rm -f "$SB_BF" "$SB_DB" >/dev/null 2>&1; rm -rf "$TMP"; }
trap cleanup EXIT
sb() { docker exec "$SB_DB" psql -U ssf -d ssf -tAc "$1"; }
now() { date -u +%T.%N | cut -c1-12; }
DSN="postgresql://ssf:ssf_lab_pw@$SB_DB:5432/ssf"
CONSIST="SELECT count(*) FROM customers WHERE full_name IS DISTINCT FROM CASE WHEN last_name = '' THEN first_name ELSE first_name || ' ' || last_name END"
bf_run() { docker run "$@" --name "$SB_BF" --network ssf-net -v "$ROOT/ssf/backfill.py:/backfill.py:ro" \
  -e DATABASE_URL="$DSN" -e BATCH_SIZE="$BATCH" -e PAUSE_MS=200 ssf-app:v4 python /backfill.py; }

echo "# D3 kill the backfill mid-batch, then restart, on a sandbox ($(date -u +%FT%TZ))"
echo "## expected (written before the run)"
echo "- the kill is issued right after a poll sees the batch statement active (mid-batch, best effort); container exit code 137 (SIGKILL)"
echo "- after the kill: checkpoint last_id is a multiple of $BATCH, rows_done = last_id, rows with first_name set = rows_done, rows with id > last_id and first_name set = 0 (the in-flight batch was rolled back together with its checkpoint update)"
echo "- restart: START line shows resume_from_id = that last_id and rows_done_so_far = that rows_done, then FINISHED"
echo "- end: rows_done = 2000000 (every seeded row counted exactly once), state finished, rows_still_null = 0, consistency query = 0"
echo "- deviation from SSF-5, on purpose: batches of $BATCH instead of 5000, because a 5000-row batch lasts only about 15 ms (my estimate from 294.8s / 1379 iterations minus the 200 ms pause), too short to hit with docker kill"
echo "## actual"

docker rm -f "$SB_BF" "$SB_DB" >/dev/null 2>&1
mkdir -p "$TMP/mig" && cp "$ROOT"/migrations/V1__* "$ROOT"/migrations/V2__* "$ROOT"/migrations/V3__* "$TMP/mig/"
docker run -d --name "$SB_DB" --network ssf-net -e POSTGRES_USER=ssf -e POSTGRES_PASSWORD=ssf_lab_pw -e POSTGRES_DB=ssf postgres:16 >/dev/null
until docker exec "$SB_DB" pg_isready -h localhost -U ssf -d ssf >/dev/null 2>&1; do sleep 1; done
docker run --rm --name ssf-sbx-flyway --network ssf-net -v "$TMP/mig:/flyway/migrations:ro" "$FLYWAY_IMAGE" \
  -locations=filesystem:/flyway/migrations -url="jdbc:postgresql://$SB_DB:5432/ssf" -user=ssf -password=ssf_lab_pw -connectRetries=10 migrate 2>&1 | grep -E "Successfully applied|ERROR"
N0=$(sb "SELECT count(*) FROM customers WHERE first_name IS NULL")
echo "sandbox ready: rows to backfill (first_name IS NULL) = $N0"

echo "-- start backfill (detached), batch=$BATCH"
bf_run -d >/dev/null
for i in $(seq 1 200); do
  L=$(sb "SELECT coalesce(max(last_id),0) FROM ssf_ops.backfill_checkpoint" 2>/dev/null || echo 0)
  [ "${L:-0}" -ge 750000 ] && break; sleep 0.1
done
echo "[$(now)] checkpoint reached last_id=$L, now waiting for a batch statement to be active"
caught=0; polls=0
for i in $(seq 1 600); do
  polls=$i
  a=$(sb "SELECT count(*) FROM pg_stat_activity WHERE datname='ssf' AND state='active' AND query LIKE '%WITH b AS%' AND pid <> pg_backend_pid()" 2>/dev/null)
  if [ "$a" = "1" ]; then t_seen=$(now); docker kill "$SB_BF" >/dev/null; t_kill=$(now); caught=1; break; fi
  sleep 0.02
done
echo "batch statement seen active: $([ $caught = 1 ] && echo yes || echo NO) (poll #$polls); seen at $t_seen, kill returned at $t_kill"
sleep 3
echo "container exit code after kill: $(docker inspect -f '{{.State.ExitCode}}' "$SB_BF")"
docker logs "$SB_BF" 2>&1 | tail -2

echo "-- state right after the kill"
read -r KL KD KS <<< "$(sb "SELECT last_id, rows_done, state FROM ssf_ops.backfill_checkpoint WHERE job='split_full_name'" | tr '|' ' ')"
echo "checkpoint: last_id=$KL rows_done=$KD state=$KS"
echo "rows with first_name set (all): $(sb "SELECT count(*) FROM customers WHERE first_name IS NOT NULL")"
echo "rows with first_name set and id <= last_id: $(sb "SELECT count(*) FROM customers WHERE first_name IS NOT NULL AND id <= $KL")"
echo "rows with first_name set and id > last_id (must be 0): $(sb "SELECT count(*) FROM customers WHERE first_name IS NOT NULL AND id > $KL")"
echo "backend sessions still running a batch 3s after the kill: $(sb "SELECT count(*) FROM pg_stat_activity WHERE datname='ssf' AND query LIKE '%WITH b AS%' AND state <> 'idle' AND pid <> pg_backend_pid()")"

echo "-- restart the backfill (foreground)"
docker rm -f "$SB_BF" >/dev/null 2>&1
s=$(date +%s.%N)
bf_run --rm > "$TMP/restart.log" 2>&1
e=$(date +%s.%N)
grep -E "START|FINISHED|PAUSED|ABORTED" "$TMP/restart.log"
awk -v s="$s" -v e="$e" 'BEGIN{printf "restart run time: %.1fs\n", e-s}'

echo "-- final state"
sb "SELECT 'checkpoint: last_id='||last_id||' rows_done='||rows_done||' state='||state FROM ssf_ops.backfill_checkpoint WHERE job='split_full_name'"
echo "rows_still_null: $(sb "SELECT count(*) FROM customers WHERE first_name IS NULL")"
echo "consistency query (must be 0): $(sb "$CONSIST")"
echo "rows_done equals the starting N0 ($N0): $(sb "SELECT rows_done = $N0 FROM ssf_ops.backfill_checkpoint WHERE job='split_full_name'")"
