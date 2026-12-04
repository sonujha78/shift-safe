#!/usr/bin/env bash
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SSF="$ROOT/ssf/ssf"
R="$ROOT/docs/results"
psqlx() { docker exec ssf-db psql -U ssf -d ssf "$@"; }

echo "# SSF-7 constraints and index drill ($(date -u +%FT%TZ))"
echo "## expected (written before the run)"
echo "- every step succeeds; V4 and V6 are short (my guess: under 1s), V5 and V7 take a few seconds (a guess); V7 finishes inside the 60s statement_timeout"
echo "- lock_waiters stays 0 in the sampler for the whole run"
echo "- after V4 both checks have convalidated=f, after V5 convalidated=t"
echo "- after V7 idx_customers_lower_email has indisvalid=t"
echo "- k6 150s: 0 failed requests, p95 < 300 ms"
echo "- at the end first_name and last_name are NOT NULL and the helper checks are gone"
echo "## actual"
"$SSF" check || { echo "ABORT: consistency check not 0"; exit 1; }
psqlx -tAc "SELECT 'rows with NULL first/last before: '||count(*) FROM customers WHERE first_name IS NULL OR last_name IS NULL"

touch /tmp/ssf_c_on
( while [ -f /tmp/ssf_c_on ]; do
    psqlx -tAc "SELECT now()::time(1)||' lock_waiters='||count(*) FILTER (WHERE wait_event_type='Lock')||' conns='||count(*) FROM pg_stat_activity WHERE datname='ssf'"
    sleep 0.5
  done > "$R/constraints-lock-sampler.txt" 2>&1 ) &
SAMPLER=$!
"$SSF" load 150s constraints-under-load > "$ROOT/docs/tmp/constraints-k6.txt" 2>&1 &
K6=$!
sleep 10

step() {  # $1 = target version, $2 = label
  local s e out
  echo "-- $2 [$(date -u +%T)]"
  s=$(date +%s.%N)
  out=$("$SSF" migrate -target="$1" 2>&1)
  e=$(date +%s.%N)
  echo "$out" | grep -E "Migrating schema|Successfully applied|ERROR|Error" 
  awk -v s="$s" -v e="$e" 'BEGIN{printf "wall time incl. docker start: %.2fs\n", e-s}'
}
conchk() { psqlx -tAc "SELECT conname||' convalidated='||convalidated FROM pg_constraint WHERE conrelid='customers'::regclass AND contype='c' ORDER BY conname"; }

step 4 "V4 add NOT VALID checks";  conchk; sleep 5
step 5 "V5 validate checks";       conchk; sleep 5
step 6 "V6 set NOT NULL, drop checks"; sleep 5
step 7 "V7 concurrent index on lower(email)"
psqlx -tAc "SELECT indexrelid::regclass||' indisvalid='||indisvalid||' indisready='||indisready FROM pg_index WHERE indrelid='customers'::regclass ORDER BY 1"

echo "[$(date -u +%T)] steps done, waiting for k6"
wait $K6
rm -f /tmp/ssf_c_on; wait $SAMPLER 2>/dev/null
cp "$ROOT/docs/tmp/constraints-k6.txt" "$R/constraints-under-load.txt"
echo "-- k6"
grep -E "✓|✗|checks_failed|http_req_failed\.|http_req_duration\.\.|http_reqs" "$ROOT/docs/tmp/constraints-k6.txt"
echo "-- lock waiters seen in sampler (value: count of samples)"
grep -o 'lock_waiters=[0-9]*' "$R/constraints-lock-sampler.txt" | sort | uniq -c
echo "-- peak connections"; awk -F'conns=' '{print $2+0}' "$R/constraints-lock-sampler.txt" | sort -n | tail -1
echo "-- final schema"; psqlx -c "\d customers"
"$SSF" info 2>&1 | tail -12
"$SSF" check
