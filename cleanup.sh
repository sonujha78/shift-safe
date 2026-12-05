#!/usr/bin/env bash
# Removes ONLY items of this project (names starting with ssf-). Default is read-only: it lists and removes nothing.
# Run `./cleanup.sh --yes` to delete. It never runs docker system prune and never touches other projects.
set -euo pipefail
YES=0; [ "${1:-}" = "--yes" ] && YES=1

containers=$(docker ps -a --format '{{.Names}}' | grep '^ssf-' || true)
network=$(docker network ls --format '{{.Name}}' | grep -x 'ssf-net' || true)
volume=$(docker volume ls --format '{{.Name}}' | grep -x 'ssf-pgdata' || true)
images=$(docker images --format '{{.Repository}}:{{.Tag}}' | grep -E '^ssf-app:v[1-4]$' || true)

echo "== containers (ssf-*):";  echo "${containers:-  (none)}"
echo "== network:";             echo "${network:-  (none)}"
echo "== volume:";              echo "${volume:-  (none)}"
echo "== images (ssf-app:v1..v4):"; echo "${images:-  (none)}"
echo "== NOT handled here: pulled images (postgres, flyway, nginx, k6), ~/shift-safe, the downloaded ZIP. Check those by hand."

if [ "$YES" -ne 1 ]; then
  echo "READ-ONLY: nothing was removed. Run ./cleanup.sh --yes to delete the items above."
  exit 0
fi
[ -n "$containers" ] && docker rm -f $containers >/dev/null && echo "removed containers"
[ -n "$network" ]    && docker network rm ssf-net >/dev/null && echo "removed network ssf-net"
[ -n "$volume" ]     && docker volume rm ssf-pgdata >/dev/null && echo "removed volume ssf-pgdata"
[ -n "$images" ]     && docker rmi $images >/dev/null && echo "removed images"
echo "done"
