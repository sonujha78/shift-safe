#!/usr/bin/env bash
# D9: (A) ssf contract without a fresh backup is refused, (B) restore drill in a SANDBOX (ssf-sbx-db), live db untouched.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SSF="$ROOT/ssf/ssf"
SB_DB=ssf-sbx-db
DUMP="$ROOT/backups/ssf-20261204T103151Z.dump"
cleanup() { docker rm -f "$SB_DB" >/dev/null 2>&1; }
trap cleanup EXIT
sb() { docker exec "$SB_DB" psql -U ssf -d ssf -tAc "$1"; }
now() { date +%s.%N; }
dur() { awk -v s="$1" -v e="$2" 'BEGIN{printf "%.2f", e-s}'; }
facts() {
  echo "  rows: $(sb "SELECT count(*) FROM customers")"
  echo "  full_name column present: $(sb "SELECT count(*) FROM information_schema.columns WHERE table_name='customers' AND column_name='full_name'")"
}
restore() {
  local s e
  s=$(now); docker exec -i "$SB_DB" pg_restore -U ssf -d ssf --no-owner --no-privileges < "$DUMP" > /tmp/ssf_d9_restore.log 2>&1; local rc=$?; e=$(now)
  echo "  pg_restore exit code $rc, time $(dur "$s" "$e")s, log lines: $(wc -l < /tmp/ssf_d9_restore.log)"
}

echo "# D9 contract without fresh backup, then restore drill ($(date -u +%FT%TZ))"
echo "## expected (written before the run)"
echo "- A: ssf contract: [2/3] REFUSED (newest backup older than 900s), [1/3] OK for both replicas (v4 for more than 600s) and [3/3] OK (approval file still present), exit 1, 'Nothing was changed'. V9 is already applied from SSF-8, so this only tests the backup guard."
echo "- B: restoring the pre-contract dump into a sandbox takes about 5 to 10 s (guess based on D1: a 27M dump restored in 5s). The restored table has the full_name column. Some rows have full_name NULL, because app v4 never wrote it for rows created after the roll and before the dump. After a simulated accidental DROP COLUMN in the sandbox the column is gone; after drop database + restore it is back."
echo "- B: live db has more rows than the dump (rows created after the backup would be lost by a restore over live)."
echo "## actual"
[ -f "$DUMP" ] || { echo "ABORT: dump $DUMP not found"; exit 1; }
echo "dump used: $(basename "$DUMP"), $(du -h "$DUMP" | cut -f1)"

echo "-- A: ssf contract with only stale backups"
echo "newest backup age: $(( $(date +%s) - $(stat -c %Y "$(ls -t "$ROOT"/backups/*.dump | head -1)") ))s"
"$SSF" contract; echo "exit_code=$?"
"$SSF" info 2>&1 | grep -E "^\| Versioned \| 9 "

echo "-- B: restore drill in sandbox"
docker rm -f "$SB_DB" >/dev/null 2>&1
docker run -d --name "$SB_DB" --network ssf-net -e POSTGRES_USER=ssf -e POSTGRES_PASSWORD=ssf_lab_pw -e POSTGRES_DB=ssf postgres:16 >/dev/null
until docker exec "$SB_DB" pg_isready -h localhost -U ssf -d ssf >/dev/null 2>&1; do sleep 1; done
echo "1) restore of the pre-contract dump:"; restore; facts
echo "  rows with full_name NULL: $(sb "SELECT count(*) FROM customers WHERE full_name IS NULL")"
echo "  rows with full_name set that differ from first/last: $(sb "SELECT count(*) FROM customers WHERE full_name IS NOT NULL AND full_name IS DISTINCT FROM CASE WHEN last_name = '' THEN first_name ELSE first_name || ' ' || last_name END")"
echo "  live db rows right now (for comparison): $(docker exec ssf-db psql -U ssf -d ssf -tAc "SELECT count(*) FROM customers")"
echo "2) simulate the accident: DROP COLUMN full_name in the sandbox"
sb "ALTER TABLE customers DROP COLUMN full_name" >/dev/null; facts
echo "3) recover: drop the sandbox database, create it again, restore from the dump"
s=$(now)
docker exec "$SB_DB" psql -U ssf -d postgres -c "DROP DATABASE ssf WITH (FORCE)" -c "CREATE DATABASE ssf OWNER ssf" >/dev/null 2>&1
echo "  database recreated in $(dur "$s" "$(now)")s"
restore; facts
s2=$(now); echo "  total recovery time (drop db + create + restore): $(dur "$s" "$(now)")s"
