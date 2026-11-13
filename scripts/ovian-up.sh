#!/usr/bin/env bash
# Bring the Ovian stack back after the Docker daemon (re)starts.
#
# dockerd on this host runs without live-restore, so every daemon restart kills the running containers while it
# initialises and then declines to restart them ("ShouldRestart failed … restart canceled"), whatever their restart
# policy. systemd runs this script from ovian.service each time docker.service becomes active: it starts the main
# compose project and every spawned world (worlds/<id>.env) the hub does not list as closed or ended.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."

for _ in $(seq 1 120); do                       # the daemon reports ready before it finishes restoring containers
  docker info >/dev/null 2>&1 && break
  sleep 5
done

docker compose up -d

closed=""
if out=$(docker compose exec -T db psql -U ovian ovian_hub -Atc "select id from worlds where status in ('closed','ended')" 2>/dev/null); then
  closed=$out
fi

for env in worlds/*.env; do
  id=$(basename "$env" .env)
  [ "$id" = example ] && continue
  if grep -qx "$id" <<<"$closed"; then
    echo "world $id is closed on the hub, left stopped"
    continue
  fi
  docker compose -p "ovian-$id" --env-file "$env" -f docker-compose.world.yml start || echo "world $id: start failed" >&2
done
