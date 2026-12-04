#!/usr/bin/env bash
# usage: ci-flyway.sh <migrations-dir> <flyway command...>   (needs $JDBC)
set -euo pipefail
dir="$(cd "$1" && pwd)"; shift
docker run --rm --network host -v "$dir:/flyway/migrations:ro" "${FLYWAY_IMAGE:-flyway/flyway:13.13.0}" \
  -locations=filesystem:/flyway/migrations -url="$JDBC" -user=ssf -password=ssf_lab_pw -connectRetries=10 -postgresql.transactional.lock=false "$@"
