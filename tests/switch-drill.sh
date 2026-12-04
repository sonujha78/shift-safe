#!/usr/bin/env bash
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SSF="$ROOT/ssf/ssf"
R="$ROOT/docs/results"
psqlx() { docker exec ssf-db psql -U ssf -d ssf -tAc "$1"; }
health() { echo "health app1: $(curl -s localhost:24001/health)"; echo "health app2: $(curl -s localhost:24002/health)"; }
same() { if diff -q "$R/$1.snapshot.txt" "$R/$2.snapshot.txt" >/dev/null; then echo "IDENTICAL  $1 vs $2"; else echo "DIFFERENT  $1 vs $2"; fi; }

echo "# SSF-6 switch drill ($(date -u +%FT%TZ))"
echo "## expected (written before the run)"
echo "- G1: 'ssf switch on' is refused (exit 1) while an inconsistent row exists"
echo "- k6 180s over the whole sequence: 0 failed requests, p95 < 300 ms"
echo "- snapshots s0 (v2), s1 (v3, READ_NEW=false), s2 (v3, READ_NEW=true), s3 (after switch off) are all identical"
echo "- probe row: after switch on, GET shows 'Changed Row' (reads new columns); after switch off, 'Probe Row'"
echo "## actual"

echo "-- G1: guard"
psqlx "INSERT INTO customers (full_name, email) VALUES ('Guard Probe', 'guard-probe@example.com')" >/dev/null
"$SSF" switch on; echo "ssf switch on exit_code=$?"
psqlx "DELETE FROM customers WHERE email = 'guard-probe@example.com'" >/dev/null
"$SSF" check

echo "-- main sequence under load"
"$SSF" load 180s switch-drill > "$ROOT/docs/tmp/switch-k6.txt" 2>&1 &
K6=$!
sleep 5
echo "[$(date -u +%T)] snapshot s0 on v2"; "$SSF" snapshot s0-v2
echo "[$(date -u +%T)] roll to v3, READ_NEW=false"; "$SSF" roll v3 2>&1 | grep "roll:"
health
"$SSF" snapshot s1-v3-read-old
echo "[$(date -u +%T)] switch on"; "$SSF" switch on 2>&1 | grep -E "consistency|switch:|roll:|REFUSED"
health
"$SSF" snapshot s2-v3-read-new
pid=$(curl -s -X POST localhost:24080/customers -H 'Content-Type: application/json' -d '{"full_name":"Probe Row","email":"probe-switch@example.com"}' | grep -o '"id":[0-9]*' | cut -d: -f2)
psqlx "UPDATE customers SET first_name = 'Changed' WHERE id = $pid" >/dev/null
echo "probe GET with READ_NEW=true : $(curl -s localhost:24080/customers/$pid)"
echo "[$(date -u +%T)] switch off"; "$SSF" switch off 2>&1 | grep -E "switch:|roll:"
health
echo "probe GET with READ_NEW=false: $(curl -s localhost:24080/customers/$pid)"
"$SSF" snapshot s3-after-off
psqlx "DELETE FROM customers WHERE id = $pid" >/dev/null
echo "[$(date -u +%T)] sequence done, waiting for k6"
wait $K6
cp "$ROOT/docs/tmp/switch-k6.txt" "$R/switch-drill-k6.txt"
echo "-- k6"
grep -E "✓|✗|checks_failed|http_req_failed\.|http_req_duration\.\.|http_reqs" "$ROOT/docs/tmp/switch-k6.txt"
echo "-- snapshot diffs"
same s0-v2 s1-v3-read-old; same s1-v3-read-old s2-v3-read-new; same s2-v3-read-new s3-after-off
echo "-- final check"; "$SSF" check
