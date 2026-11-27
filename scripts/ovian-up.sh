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

# A daemon that adopts containers left running by its crashed predecessor does not rebuild their port forwarding
# (no NAT rule, no docker-proxy), so the containers run and the site is unreachable. Recreating them does.
port=$(grep -oE '^OVIAN_API_PORT=.*' .env 2>/dev/null | cut -d= -f2)
if ! curl -sf -o /dev/null --retry 20 --retry-delay 3 --retry-connrefused --max-time 10 "http://127.0.0.1:${port:-47080}/health"; then
  echo "published ports do not answer, recreating the containers"
  docker compose up -d --force-recreate $(docker compose config --services | grep -vx db)
fi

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
