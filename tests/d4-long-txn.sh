#!/usr/bin/env bash
# D4: long transaction open on customers, then a migration. SANDBOX COPY only (ssf-sbx-*).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SSF="$ROOT/ssf/ssf"; R="$ROOT/docs/results"
SB_DB=ssf-sbx-db; SB_APP=ssf-sbx-app
FLYWAY_IMAGE="${SSF_FLYWAY_IMAGE:-flyway/flyway:13.13.0}"
TMP=$(mktemp -d)
cleanup() { rm -f /tmp/ssf_d4_on; docker rm -f "$SB_APP" "$SB_DB" >/dev/null 2>&1; rm -rf "$TMP"; }
trap cleanup EXIT
sb() { docker exec "$SB_DB" psql -U ssf -d ssf -tAc "$1"; }
k6sum() { grep -E "✓|✗|checks_failed|http_req_failed\.|http_req_duration\.\.|http_reqs|dropped_iterations" "$1"; }
now() { date -u +%T.%N | cut -c1-12; }
fw() {
  docker run --rm --name ssf-sbx-flyway --network ssf-net -v "$TMP/mig:/flyway/migrations:ro" "$FLYWAY_IMAGE" \
    -locations=filesystem:/flyway/migrations \
    -url="jdbc:postgresql://$SB_DB:5432/ssf?options=-c%20lock_timeout=3s%20-c%20statement_timeout=60s" \
    -user=ssf -password=ssf_lab_pw -connectRetries=10 -postgresql.transactional.lock=false migrate
}

echo "# D4 long transaction, then a migration, on a sandbox copy ($(date -u +%FT%TZ))"
echo "## expected (written before the run)"
echo "- project doc: the migration gives up at lock_timeout (3 s), app traffic is unaffected, a retry after closing the transaction succeeds."
echo "- attempt 1 fails with 'canceling statement due to lock timeout' after about 3 s of waiting; nothing is applied (column absent, no history row for V10)."
echo "- my doubt about 'traffic unaffected': the waiting ALTER holds a place in the lock queue, so app queries on customers queue behind it until the lock_timeout fires. I expect queries waiting on locks, max latency around 3 s, 0 failed requests. Whether p95 crosses 300 ms I cannot say in advance (about 3 s x 200/s = 600 requests, around 5% of the run, so borderline)."
echo "- attempt 2, after the long transaction is closed, succeeds and the column exists."
echo "## actual"

docker rm -f "$SB_APP" "$SB_DB" >/dev/null 2>&1
docker exec ssf-db pg_dump -U ssf -d ssf -Fc > "$TMP/live.dump" && echo "dumped live db: $(du -h "$TMP/live.dump" | cut -f1)"
docker run -d --name "$SB_DB" --network ssf-net -e POSTGRES_USER=ssf -e POSTGRES_PASSWORD=ssf_lab_pw -e POSTGRES_DB=ssf postgres:16 >/dev/null
until docker exec "$SB_DB" pg_isready -h localhost -U ssf -d ssf >/dev/null 2>&1; do sleep 1; done
docker exec -i "$SB_DB" pg_restore -U ssf -d ssf --no-owner --no-privileges < "$TMP/live.dump" >"$TMP/restore.log" 2>&1
sb "SELECT 'sandbox rows: '||count(*)||', schema history rows: '||(SELECT count(*) FROM flyway_schema_history) FROM customers"
docker run -d --name "$SB_APP" --network ssf-net -e DATABASE_URL="postgresql://ssf:ssf_lab_pw@$SB_DB:5432/ssf" ssf-app:v4 >/dev/null
until docker exec "$SB_APP" python -c "import urllib.request; urllib.request.urlopen('http://localhost:8000/health')" >/dev/null 2>&1; do sleep 1; done
echo "sandbox app is healthy"

mkdir -p "$TMP/mig" && cp "$ROOT"/migrations/* "$TMP/mig/"
cat > "$TMP/mig/V10__d4_probe.sql" << 'SQL'
SET lock_timeout = '3s';
SET statement_timeout = '60s';
ALTER TABLE customers ADD COLUMN d4_probe integer;
SQL

touch /tmp/ssf_d4_on
( while [ -f /tmp/ssf_d4_on ]; do
    sb "SELECT now()::time(1)||' lock_waiters='||count(*) FILTER (WHERE wait_event_type='Lock')||' conns='||count(*) FROM pg_stat_activity WHERE datname='ssf'"
    sleep 0.5
  done > "$R/d4-lock-sampler.txt" 2>&1 ) &
SAMP=$!
BASE_URL="http://$SB_APP:8000" K6_SCRIPT=load-open.js "$SSF" load 60s d4-long-txn > "$ROOT/docs/tmp/d4-k6.txt" 2>&1 &
K6=$!
sleep 15

echo "[$(now)] opening a long transaction (SELECT, then pg_sleep(25)) that keeps a lock on customers"
LT=$(date +%s)
docker exec -d "$SB_DB" psql -U ssf -d ssf -c "BEGIN; SELECT 1 FROM customers LIMIT 1; SELECT pg_sleep(25); COMMIT;"
sleep 4
echo "long transaction check: $(sb "SELECT count(*)||' session, xact_age '||coalesce(max(now()-xact_start)::interval(0)::text,'-') FROM pg_stat_activity WHERE datname='ssf' AND query LIKE '%pg_sleep(25)%' AND pid <> pg_backend_pid()")"

echo "-- attempt 1 [$(now)]"
s1=$(date +%s.%N)
( fw > "$TMP/a1.log" 2>&1; echo $? > "$TMP/a1.rc" ) &
FW1=$!
sleep 3
echo "queries waiting on locks about 3 s into attempt 1 (query text : count):"
sb "SELECT left(regexp_replace(query,'\s+',' ','g'),50)||' : '||count(*) FROM pg_stat_activity WHERE datname='ssf' AND wait_event_type='Lock' GROUP BY 1 ORDER BY count(*) DESC"
wait $FW1
e1=$(date +%s.%N)
echo "attempt 1 exit code $(cat "$TMP/a1.rc"), wall time incl. docker/JVM start $(awk -v s="$s1" -v e="$e1" 'BEGIN{printf "%.2f", e-s}')s"
grep -E "Migrating|Successfully applied|ERROR: Migration|Message" "$TMP/a1.log" | head -4
echo "column d4_probe present after attempt 1: $(sb "SELECT count(*) FROM information_schema.columns WHERE table_name='customers' AND column_name='d4_probe'")"
echo "history row for version 10 after attempt 1: $(sb "SELECT count(*) FROM flyway_schema_history WHERE version='10'")"

while [ $(( $(date +%s) - LT )) -lt 27 ]; do sleep 1; done
echo "long transaction still open before retry: $(sb "SELECT count(*) FROM pg_stat_activity WHERE datname='ssf' AND query LIKE '%pg_sleep(25)%' AND pid <> pg_backend_pid()")"
echo "-- attempt 2, after the long transaction is closed [$(now)]"
fw > "$TMP/a2.log" 2>&1; echo "attempt 2 exit code $?"
grep -E "Migrating|Successfully applied|ERROR: Migration|Message" "$TMP/a2.log" | head -4
echo "column d4_probe present after attempt 2: $(sb "SELECT count(*) FROM information_schema.columns WHERE table_name='customers' AND column_name='d4_probe'")"
echo "history row for version 10 after attempt 2: $(sb "SELECT count(*)||' success='||coalesce(bool_and(success)::text,'-') FROM flyway_schema_history WHERE version='10'")"

wait $K6; echo "k6 exit code: $? (99 means a threshold failed)"
rm -f /tmp/ssf_d4_on; wait $SAMP 2>/dev/null
cp "$ROOT/docs/tmp/d4-k6.txt" "$R/d4-k6.txt"
echo "-- k6 over the whole run"; k6sum "$ROOT/docs/tmp/d4-k6.txt"
echo "-- sampler: peak lock_waiters $(awk -F'lock_waiters=' '{print $2+0}' "$R/d4-lock-sampler.txt" | sort -n | tail -1), samples with lock_waiters>0: $(grep -vc 'lock_waiters=0 ' "$R/d4-lock-sampler.txt")"
