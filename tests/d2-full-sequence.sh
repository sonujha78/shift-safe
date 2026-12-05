#!/usr/bin/env bash
# D2: reset the lab (database ssf only) and run the full safe sequence SSF-4 to SSF-8 under continuous k6 load.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SSF="$ROOT/ssf/ssf"; R="$ROOT/docs/results"
COMPOSE="docker compose -f $ROOT/deploy/docker-compose.yaml"
PH="$R/d2-phases.txt"; : > "$PH"
psqlx() { docker exec ssf-db psql -U ssf -d ssf -tAc "$1"; }
phase() { echo "$1 $(date +%s.%N)" >> "$PH"; echo "[$(date -u +%T)] == $1"; }
health() { echo "  health app1: $(curl -s localhost:24001/health)  app2: $(curl -s localhost:24002/health)"; }

echo "# D2 full safe sequence under continuous load, run 2 after the backfill fix ($(date -u +%FT%TZ))"
echo "## expected (written before the run)"
echo "- every phase: 0 failed requests and p95 < 300 ms (project doc). Phases: baseline v1, V3 expand, roll v2, backfill, roll v3, switch on, constraints and index (V4 to V7), V8 + roll v4, 10 minute bake, contract (V9)."
echo "- backfill (batch 5000, pause 200 ms) now stops at the max id seen at START, so it finishes by itself under load: about 401 batches at about 5 batches/s = 80 to 100 s (estimate from the rate in the SSF-5 log). Run 1 took 1385.9s because it could not finish under writes."
echo "- every phase has requests (no NO DATA), the whole sequence takes about 17 minutes, and k6 (1200s) is still running when the contract finishes."
echo "- phases with replica restarts may show a max latency around 1s (seen in the 3 earlier runs with restarts; correlation only)."
echo "- at the end: full_name column gone, ssf check says nothing to compare, ssf drift says NO DRIFT."
echo "- the contract guard refusals were already shown in SSF-8 and D9; here only the success path is run."
echo "## actual"

echo "-- reset: database ssf inside ssf-db only (backups/, volume, network, images untouched)"
docker exec ssf-db psql -U ssf -d postgres -c "DROP DATABASE IF EXISTS ssf WITH (FORCE)" -c "CREATE DATABASE ssf OWNER ssf" || { echo "ABORT: reset failed"; exit 1; }
"$SSF" migrate -target=2 2>&1 | grep -E "Successfully applied|ERROR"
SSF_APP1_IMAGE=ssf-app:v1 SSF_APP2_IMAGE=ssf-app:v1 READ_NEW=false $COMPOSE up -d --no-build --wait 2>&1 | tail -3
echo "lab state: rows=$(psqlx "SELECT count(*) FROM customers"), apps: $(docker inspect -f '{{.Config.Image}}' ssf-app1) / $(docker inspect -f '{{.Config.Image}}' ssf-app2)"
health
[ "$(psqlx "SELECT count(*) FROM customers")" = "2000000" ] || { echo "ABORT: lab not at 2000000 rows"; exit 1; }

K6_OUT=d2.k6.json.gz "$SSF" load 1200s d2-safe-sequence > "$ROOT/docs/tmp/d2-k6.txt" 2>&1 &
K6=$!
touch /tmp/ssf_d2_on
( while [ -f /tmp/ssf_d2_on ]; do
    psqlx "SELECT now()::time(1)||' lock_waiters='||count(*) FILTER (WHERE wait_event_type='Lock')||' conns='||count(*) FROM pg_stat_activity WHERE datname='ssf'"
    sleep 0.5
  done > "$R/d2-lock-sampler.txt" 2>&1 ) &
SAMP=$!

phase "P0 baseline v1";               sleep 60
phase "P1 expand V3";                 "$SSF" migrate -target=3 2>&1 | grep -E "Successfully applied|ERROR"; sleep 15
phase "P2 roll v2";                   "$SSF" roll v2 2>&1 | grep "roll:"; health; sleep 15
phase "P3 backfill (5000/200ms)";     "$SSF" backfill start > "$R/d2-backfill.log" 2>&1; grep -E "START|FINISHED" "$R/d2-backfill.log"; echo "  PAUSED/ABORTED lines: $(grep -cE 'PAUSED|ABORTED' "$R/d2-backfill.log")"
phase "P4 roll v3 (READ_NEW=false)";  "$SSF" roll v3 2>&1 | grep "roll:"; health; sleep 10
phase "P5 switch on (READ_NEW=true)"; "$SSF" switch on 2>&1 | grep -E "consistency|switch:|REFUSED"; health; sleep 15
phase "P6 constraints and index";     for v in 4 5 6 7; do "$SSF" migrate -target=$v 2>&1 | grep -E "Successfully applied|ERROR"; sleep 4; done
phase "P7 V8 and roll v4";            "$SSF" migrate -target=8 2>&1 | grep -E "Successfully applied|ERROR"; "$SSF" roll v4 2>&1 | grep "roll:"; health; T_ROLL=$(date +%s)
phase "P8 bake window (10 min)";      sleep $(( 615 - ($(date +%s) - T_ROLL) ))
phase "P9 backup, approve, contract"; "$SSF" backup; "$SSF" approve; "$SSF" contract; echo "  contract exit_code=$?"
phase "P10 after contract";           if docker ps --format '{{.Names}}' | grep -q "^ssf-k6"; then echo "  k6 still running at the end of the sequence: yes"; else echo "  k6 ALREADY FINISHED before the end of the sequence: run is NOT continuous"; fi; sleep 10; echo "  waiting for k6 to finish"; wait $K6
rm -f /tmp/ssf_d2_on; wait $SAMP 2>/dev/null
cp "$ROOT/docs/tmp/d2-k6.txt" "$R/d2-k6-summary.txt"

echo "-- k6 over the whole run"
grep -E "✓|✗|checks_failed|http_req_failed\.|http_req_duration\.\.|http_reqs" "$ROOT/docs/tmp/d2-k6.txt"
echo "-- per-phase report (from k6 JSON output)"
python3 "$ROOT/tests/d2-report.py" "$PH" "$R/d2.k6.json.gz" "$R/d2-phase-report.txt"
echo "-- lock_waiters samples (value: count)"; grep -o 'lock_waiters=[0-9]*' "$R/d2-lock-sampler.txt" | sort | uniq -c
echo "-- peak connections: $(awk -F'conns=' '{print $2+0}' "$R/d2-lock-sampler.txt" | sort -n | tail -1)"
echo "-- end state"
"$SSF" check
psqlx "SELECT 'full_name column present: '||count(*) FROM information_schema.columns WHERE table_name='customers' AND column_name='full_name'"
psqlx "SELECT 'rows: '||count(*)||', first/last NULL: '||count(*) FILTER (WHERE first_name IS NULL OR last_name IS NULL) FROM customers"
"$SSF" info 2>&1 | grep -E "^\| Versioned"
health
echo "-- ssf drift"; "$SSF" drift; echo "drift exit_code=$?"
