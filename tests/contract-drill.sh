#!/usr/bin/env bash
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SSF="$ROOT/ssf/ssf"
R="$ROOT/docs/results"
psqlx() { docker exec ssf-db psql -U ssf -d ssf -tAc "$1"; }
stamp() { echo "[$(date -u +%T)] $*"; }
health() { echo "health app1: $(curl -s localhost:24001/health)"; echo "health app2: $(curl -s localhost:24002/health)"; }

echo "# SSF-8 contract drill ($(date -u +%FT%TZ))"
echo "## expected (written before the run)"
echo "- switch on: check 0, then both replicas restart with read_new=true; V8 applies in well under 1s (a guess); roll v4: both replicas report version v4"
echo "- step 4 (contract right after the roll): 4 guards fail, [1/3] REFUSED for both replicas because of the 600s bake window, [2/3] no backup, [3/3] no approval; exit 1"
echo "- step 6 (fresh backup, no approval): only [3/3] REFUSED, exit 1"
echo "- step 7 (backup aged 20 minutes with touch -d, simulated): [2/3] REFUSED as too old and [3/3] REFUSED, exit 1"
echo "- step 8 (new backup + approval): all guards OK, V9 Success, full_name column present = 0"
echo "- after contract: GET and POST through the proxy work, new row has first_name and last_name, both replicas still healthy"
echo "- k6 900s over the whole sequence: 0 failed requests, p95 < 300 ms; lock_waiters: I expect none or very few; any non-zero sample is recorded"
echo "## actual"

"$SSF" load 900s contract-drill > "$ROOT/docs/tmp/contract-k6.txt" 2>&1 &
K6=$!
touch /tmp/ssf_ct_on
( while [ -f /tmp/ssf_ct_on ]; do
    psqlx "SELECT now()::time(1)||' lock_waiters='||count(*) FILTER (WHERE wait_event_type='Lock')||' conns='||count(*) FROM pg_stat_activity WHERE datname='ssf'"
    sleep 0.5
  done > "$ROOT/docs/tmp/contract-sampler.txt" 2>&1 ) &
SAMP=$!
sleep 10

stamp "1. switch on"; "$SSF" switch on 2>&1 | grep -E "consistency|switch:|roll:|REFUSED"; health
stamp "2. V8 (full_name nullable)"; "$SSF" migrate 2>&1 | grep -E "Migrating|Successfully applied|ERROR"
stamp "3. roll to v4"; "$SSF" roll v4 2>&1 | grep "roll:"; T_ROLL=$(date +%s); health
stamp "4. contract right after the roll (bake window not over)"; "$SSF" contract; echo "exit_code=$?"
WAIT=$(( 620 - ($(date +%s) - T_ROLL) )); stamp "5. waiting ${WAIT}s for the 600s bake window"; sleep "$WAIT"
stamp "6. fresh backup, no approval"; "$SSF" backup; "$SSF" contract; echo "exit_code=$?"
newest=$(ls -t "$ROOT"/backups/*.dump | head -1)
stamp "7. same backup aged with touch -d '20 minutes ago' (simulated stale backup)"; touch -d '20 minutes ago' "$newest"; "$SSF" contract; echo "exit_code=$?"
stamp "8. new backup + approval, then contract"; "$SSF" backup; "$SSF" approve; "$SSF" contract; echo "exit_code=$?"

stamp "9. checks after contract"
psqlx "SELECT 'full_name column present: '||count(*) FROM information_schema.columns WHERE table_name='customers' AND column_name='full_name'"
"$SSF" check
"$SSF" info 2>&1 | grep -E "^\| Versioned \| (7|8|9) "
health
id=$(curl -s -X POST localhost:24080/customers -H 'Content-Type: application/json' -d '{"full_name":"After Contract","email":"after-contract@example.com"}' | grep -o '"id":[0-9]*' | cut -d: -f2)
echo "GET new row: $(curl -s localhost:24080/customers/$id)"
echo "row in db (id|first|last): $(psqlx "SELECT id||'|'||first_name||'|'||last_name FROM customers WHERE id=$id")"

stamp "waiting for k6 to finish"
wait $K6
rm -f /tmp/ssf_ct_on; wait $SAMP 2>/dev/null
cp "$ROOT/docs/tmp/contract-k6.txt" "$R/contract-drill-k6.txt"
echo "-- k6"
grep -E "✓|✗|checks_failed|http_req_failed\.|http_req_duration\.\.|http_reqs" "$ROOT/docs/tmp/contract-k6.txt"
echo "-- lock_waiters samples (value: count)"
grep -o 'lock_waiters=[0-9]*' "$ROOT/docs/tmp/contract-sampler.txt" | sort | uniq -c
grep -v 'lock_waiters=0 ' "$ROOT/docs/tmp/contract-sampler.txt" > "$R/contract-lock-waiters-nonzero.txt" || true
echo "non-zero samples saved: $(wc -l < "$R/contract-lock-waiters-nonzero.txt") lines"
echo "-- peak connections: $(awk -F'conns=' '{print $2+0}' "$ROOT/docs/tmp/contract-sampler.txt" | sort -n | tail -1)"
echo "-- backups (not committed): $(ls -1 "$ROOT"/backups | wc -l) files, $(du -sh "$ROOT/backups" | cut -f1) total"
