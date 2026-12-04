#!/usr/bin/env bash
# Apply a migrations dir in the real release order: expand (to V3), backfill, then the rest.
# usage: ci-release.sh <migrations-dir>   (needs $JDBC and the venv at /tmp/venv)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dir="$1"
export PGPASSWORD=ssf_lab_pw
q() { psql -h localhost -U ssf -d ssf -tAc "$1"; }

cur=0
if [ "$(q "SELECT to_regclass('public.flyway_schema_history') IS NOT NULL")" = "t" ]; then
  cur=$(q "SELECT coalesce(max(version::int), 0) FROM flyway_schema_history WHERE success")
fi
echo "current schema version: $cur"

if [ "$cur" -lt 3 ]; then
  echo "== expand: migrate up to V3"
  "$HERE/ci-flyway.sh" "$dir" migrate -target=3
fi

if [ "$(q "SELECT count(*) FROM information_schema.columns WHERE table_name='customers' AND column_name='full_name'")" = "1" ]; then
  echo "== backfill first_name/last_name"
  DATABASE_URL="postgresql://ssf:ssf_lab_pw@localhost:5432/ssf" BATCH_SIZE=50000 PAUSE_MS=0 /tmp/venv/bin/python "$HERE/backfill.py"
else
  echo "== backfill skipped: full_name column is gone"
fi

echo "== migrate the rest"
"$HERE/ci-flyway.sh" "$dir" migrate
