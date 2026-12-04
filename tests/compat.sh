#!/usr/bin/env bash
# Compatibility tests on a scratch DB (never touches ssf-db). All names start with ssf-.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLYWAY_IMAGE="${SSF_FLYWAY_IMAGE:-flyway/flyway:13.13.0}"
DB=ssf-compat-db; APP1=ssf-compat-app1; APP2=ssf-compat-app2
P1=24091; P2=24092
FAILS=0
TMP=$(mktemp -d)
cleanup() { docker rm -f "$APP1" "$APP2" "$DB" >/dev/null 2>&1; rm -rf "$TMP"; }
trap cleanup EXIT

check() { if [ "$2" = "$3" ]; then echo "PASS  $1 (got $3)"; else echo "FAIL  $1 (expected $2, got $3)"; FAILS=$((FAILS+1)); fi; }
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
post() { curl -s -X POST "localhost:$1/customers" -H 'Content-Type: application/json' -d "$2"; }
idof() { grep -o '"id":[0-9]*' | cut -d: -f2; }
row() { docker exec "$DB" psql -U ssf -d ssf -tAc "$1"; }
fw() {
  docker run --rm --network ssf-net -v "$1:/flyway/migrations:ro" "$FLYWAY_IMAGE" \
    -locations=filesystem:/flyway/migrations -url="jdbc:postgresql://$DB:5432/ssf" \
    -user=ssf -password=ssf_lab_pw -connectRetries=10 migrate >/dev/null
}
start_app() {
  docker run -d --name "$1" --network ssf-net -p "$3:8000" \
    -e DATABASE_URL="postgresql://ssf:ssf_lab_pw@$DB:5432/ssf" "$2" >/dev/null
  for i in $(seq 1 30); do curl -s -o /dev/null "localhost:$3/health" && return; sleep 1; done
}

echo "# Compatibility tests ($(date -u +%FT%TZ))"
echo "## expected (written before the run)"
echo "- OLD schema (V1 only): v1 /health 200 + POST 201; v2 /health 503 + POST 500"
echo "- after expand (V3), no restarts: v1 POST 201 with first/last NULL; v2 /health 200, POST 201, all three columns filled (Ada Lovelace -> Ada|Lovelace, Madonna -> Madonna|)"
echo "## actual"

mkdir -p "$TMP/v1" "$TMP/v13"
cp "$ROOT"/migrations/V1__* "$TMP/v1/"
cp "$ROOT"/migrations/V1__* "$ROOT"/migrations/V3__* "$TMP/v13/"

docker rm -f "$APP1" "$APP2" "$DB" >/dev/null 2>&1
docker run -d --name "$DB" --network ssf-net -e POSTGRES_USER=ssf -e POSTGRES_PASSWORD=ssf_lab_pw -e POSTGRES_DB=ssf postgres:16 >/dev/null
until docker exec "$DB" pg_isready -h localhost -U ssf -d ssf >/dev/null 2>&1; do sleep 1; done
fw "$TMP/v1"
start_app "$APP1" ssf-app:v1 "$P1"
start_app "$APP2" ssf-app:v2 "$P2"

echo "-- phase A: OLD schema"
check "A1 v1 health on old schema" 200 "$(code localhost:$P1/health)"
check "A2 v1 POST on old schema" 201 "$(code -X POST localhost:$P1/customers -H 'Content-Type: application/json' -d '{"full_name":"Old Schema","email":"a@x.io"}')"
check "A3 v2 health on old schema (must refuse)" 503 "$(code localhost:$P2/health)"
check "A4 v2 POST on old schema (must fail)" 500 "$(code -X POST localhost:$P2/customers -H 'Content-Type: application/json' -d '{"full_name":"Old Schema","email":"b@x.io"}')"

echo "-- expand: apply V3 while both apps keep running"
fw "$TMP/v13"

echo "-- phase B: EXPANDED schema"
id1=$(post "$P1" '{"full_name":"Grace Hopper","email":"g@x.io"}' | idof)
check "B1 v1 POST after expand creates a row" yes "$([ -n "$id1" ] && echo yes || echo no)"
check "B2 v1 GET that row" 200 "$(code localhost:$P1/customers/$id1)"
check "B3 v1 row has NULL first/last (v1 does not write them)" "|" "$(row "SELECT coalesce(first_name,'')||'|'||coalesce(last_name,'') FROM customers WHERE id=$id1")"
check "B4 v2 health after expand" 200 "$(code localhost:$P2/health)"
id2=$(post "$P2" '{"full_name":"Ada Lovelace","email":"ada@x.io"}' | idof)
check "B5 v2 POST creates a row" yes "$([ -n "$id2" ] && echo yes || echo no)"
check "B6 v2 row has all three columns" "Ada Lovelace|Ada|Lovelace" "$(row "SELECT full_name||'|'||first_name||'|'||last_name FROM customers WHERE id=$id2")"
check "B7 v2 GET returns full_name" 200 "$(code localhost:$P2/customers/$id2)"
id3=$(post "$P2" '{"full_name":"Madonna","email":"m@x.io"}' | idof)
check "B8 v2 single-word name" "Madonna|Madonna|" "$(row "SELECT full_name||'|'||first_name||'|'||last_name FROM customers WHERE id=$id3")"

echo "## result: fails=$FAILS"
exit "$FAILS"
