#!/usr/bin/env bash
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SSF="$ROOT/ssf/ssf"
FAILS=0
check() { if [ "$2" = "$3" ]; then echo "PASS  $1 (got $3)"; else echo "FAIL  $1 (expected $2, got $3)"; FAILS=$((FAILS+1)); fi; }
cnt() { docker ps -a --format '{{.Names}}' | grep -c "$1" || true; }
others() { docker ps -a --format '{{.Names}}' | grep -v '^ssf-' | sort; }

echo "# SSF-11 lab lifecycle: ssf down, ssf up, ssf plan, cleanup.sh (list mode) ($(date -u +%FT%TZ))"
echo "## expected (written before the run)"
echo "- after ssf down: 0 containers named ssf-*, no volume ssf-pgdata, no network ssf-net; the list of other containers (other projects) is identical before and after"
echo "- after ssf up: 2000000 rows, both replicas on ssf-app:v1, proxy health 200, POST through the proxy 201"
echo "- ssf plan: 7 pending migrations (V3 to V9) and squawk 'Found 0 issues' (prediction)"
echo "- ./cleanup.sh without --yes removes nothing and lists only ssf- names"
echo "- ssf rollback is only an alias for ssf switch off and is not run here"
echo "## actual"
others > /tmp/ssf_others_before
echo "other (non ssf-) containers before: $(wc -l < /tmp/ssf_others_before)"

echo "-- ssf down"; "$SSF" down 2>&1 | tail -8
check "ssf- containers left after down" 0 "$(cnt '^ssf-')"
check "volume ssf-pgdata left" 0 "$(docker volume ls --format '{{.Name}}' | grep -cx 'ssf-pgdata' || true)"
check "network ssf-net left" 0 "$(docker network ls --format '{{.Name}}' | grep -cx 'ssf-net' || true)"
others > /tmp/ssf_others_after
check "other containers unchanged" same "$(diff -q /tmp/ssf_others_before /tmp/ssf_others_after >/dev/null && echo same || echo changed)"

echo "-- ssf up"; s=$(date +%s); "$SSF" up 2>&1 | tail -6; echo "ssf up took $(( $(date +%s) - s ))s"
check "rows after up" 2000000 "$(docker exec ssf-db psql -U ssf -d ssf -tAc 'SELECT count(*) FROM customers')"
check "app1 image" ssf-app:v1 "$(docker inspect -f '{{.Config.Image}}' ssf-app1)"
check "app2 image" ssf-app:v1 "$(docker inspect -f '{{.Config.Image}}' ssf-app2)"
check "proxy health" 200 "$(curl -s -o /dev/null -w '%{http_code}' localhost:24080/health)"
check "POST through proxy" 201 "$(curl -s -o /dev/null -w '%{http_code}' -X POST localhost:24080/customers -H 'Content-Type: application/json' -d '{"full_name":"Lifecycle Test","email":"lifecycle@example.com"}')"

echo "-- ssf plan"; "$SSF" plan 2>&1 | tee /tmp/ssf_plan.txt
check "pending migrations listed" 7 "$(grep -c '^  V[0-9]' /tmp/ssf_plan.txt)"
check "squawk result" "Found 0 issues in 7 files" "$(grep -o 'Found 0 issues in [0-9]* files' /tmp/ssf_plan.txt)"

echo "-- ./cleanup.sh (read-only)"
before=$(cnt '^ssf-'); "$ROOT/cleanup.sh" | tee /tmp/ssf_cleanup.txt; echo "exit_code=${PIPESTATUS[0]}"
check "containers after read-only cleanup" "$before" "$(cnt '^ssf-')"
check "non ssf- names in the container list" 0 "$(sed -n '/== containers/,/== network/p' /tmp/ssf_cleanup.txt | grep -v '^==' | grep -vc '^ssf-' || true)"
echo "## result: fails=$FAILS"
exit "$FAILS"
