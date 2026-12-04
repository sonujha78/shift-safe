#!/usr/bin/env bash
# D1: naive one-transaction migration on a SANDBOX COPY (ssf-sbx-db + ssf-sbx-app). The live lab is not touched.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SSF="$ROOT/ssf/ssf"; R="$ROOT/docs/results"
SB_DB=ssf-sbx-db; SB_APP=ssf-sbx-app
TMP=$(mktemp -d)
cleanup() { rm -f /tmp/ssf_d1_on; docker rm -f "$SB_APP" "$SB_DB" >/dev/null 2>&1; rm -rf "$TMP"; }
trap cleanup EXIT
sb() { docker exec "$SB_DB" psql -U ssf -d ssf -tAc "$1"; }
k6sum() { grep -E "✓|✗|checks_failed|http_req_failed\.|http_req_duration\.\.|http_reqs|dropped_iterations" "$1"; }

echo "# D1 naive one-transaction migration on a sandbox copy ($(date -u +%FT%TZ))"
echo "## expected (written before the run)"
echo "- project doc: requests stall while the lock is held; p95 and failures spike. This is the baseline that shows why the safe way exists."
echo "- my refined prediction: the naive transaction (SET NOT NULL scan + non-concurrent CREATE INDEX, no timeouts) takes a few seconds (guess 3 to 10s); almost all requests queue meanwhile; with the open-model k6 the p95 goes above 300 ms and the max latency is about the transaction duration."
echo "- my doubt about the doc: failed requests are probably 0 (a stall is not an error). If failures appear, they would be timeouts."
echo "- baseline (20s, no migration): 0 failed, p95 < 300 ms"
echo "## actual"

docker rm -f "$SB_APP" "$SB_DB" >/dev/null 2>&1
docker exec ssf-db pg_dump -U ssf -d ssf -Fc > "$TMP/live.dump" && echo "dumped live db: $(du -h "$TMP/live.dump" | cut -f1)"
docker run -d --name "$SB_DB" --network ssf-net -e POSTGRES_USER=ssf -e POSTGRES_PASSWORD=ssf_lab_pw -e POSTGRES_DB=ssf postgres:16 >/dev/null
until docker exec "$SB_DB" pg_isready -h localhost -U ssf -d ssf >/dev/null 2>&1; do sleep 1; done
t0=$(date +%s); docker exec -i "$SB_DB" pg_restore -U ssf -d ssf --no-owner --no-privileges < "$TMP/live.dump" >"$TMP/restore.log" 2>&1
echo "restored into sandbox in $(( $(date +%s) - t0 ))s; restore log lines: $(wc -l < "$TMP/restore.log")"
sb "SELECT 'sandbox rows: '||count(*) FROM customers"
sb "ALTER TABLE customers ALTER COLUMN last_name DROP NOT NULL" >/dev/null
sb "SELECT 'sandbox prep: last_name is nullable, rows with NULL last_name: '||count(*) FROM customers WHERE last_name IS NULL"
docker run -d --name "$SB_APP" --network ssf-net -e DATABASE_URL="postgresql://ssf:ssf_lab_pw@$SB_DB:5432/ssf" ssf-app:v4 >/dev/null
until docker exec "$SB_APP" python -c "import urllib.request; urllib.request.urlopen('http://localhost:8000/health')" >/dev/null 2>&1; do sleep 1; done
echo "sandbox app is healthy"

echo "-- baseline (open model, 20s, no migration)"
BASE_URL="http://$SB_APP:8000" K6_SCRIPT=load-open.js "$SSF" load 20s d1-baseline > "$ROOT/docs/tmp/d1-baseline-k6.txt" 2>&1
k6sum "$ROOT/docs/tmp/d1-baseline-k6.txt"

echo "-- naive migration at about 15s into a 60s run"
touch /tmp/ssf_d1_on
( while [ -f /tmp/ssf_d1_on ]; do
    sb "SELECT now()::time(1)||' lock_waiters='||count(*) FILTER (WHERE wait_event_type='Lock')||' conns='||count(*) FROM pg_stat_activity WHERE datname='ssf'"
    sleep 0.5
  done > "$R/d1-lock-sampler.txt" 2>&1 ) &
SAMP=$!
BASE_URL="http://$SB_APP:8000" K6_SCRIPT=load-open.js "$SSF" load 60s d1-naive > "$ROOT/docs/tmp/d1-naive-k6.txt" 2>&1 &
K6=$!
sleep 15
echo "[$(date -u +%T.%N | cut -c1-12)] BEGIN naive migration (no lock_timeout, no statement_timeout, one transaction)"
s=$(date +%s.%N)
docker exec -i "$SB_DB" psql -U ssf -d ssf -v ON_ERROR_STOP=1 << 'SQL'
\timing on
BEGIN;
ALTER TABLE customers ALTER COLUMN last_name SET NOT NULL;
CREATE INDEX idx_sbx_naive_email_created ON customers (lower(email), created_at);
COMMIT;
SQL
e=$(date +%s.%N)
echo "[$(date -u +%T.%N | cut -c1-12)] COMMIT done"
awk -v s="$s" -v e="$e" 'BEGIN{printf "naive migration wall time (incl. docker exec): %.2fs\n", e-s}'
wait $K6; echo "k6 exit code: $? (99 means a threshold failed)"
rm -f /tmp/ssf_d1_on; wait $SAMP 2>/dev/null
cp "$ROOT/docs/tmp/d1-naive-k6.txt" "$R/d1-naive-k6.txt"; cp "$ROOT/docs/tmp/d1-baseline-k6.txt" "$R/d1-baseline-k6.txt"
echo "-- k6 during naive migration"; k6sum "$ROOT/docs/tmp/d1-naive-k6.txt"
echo "-- sampler: peak lock_waiters $(awk -F'lock_waiters=' '{print $2+0}' "$R/d1-lock-sampler.txt" | sort -n | tail -1), samples with lock_waiters>0: $(grep -vc 'lock_waiters=0 ' "$R/d1-lock-sampler.txt")"
sb "SELECT 'sandbox after: last_name attnotnull='||attnotnull FROM pg_attribute WHERE attrelid='customers'::regclass AND attname='last_name'"
sb "SELECT 'sandbox index: '||indexrelid::regclass||' valid='||indisvalid FROM pg_index WHERE indexrelid='idx_sbx_naive_email_created'::regclass"
