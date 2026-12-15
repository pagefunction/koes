#!/usr/bin/env bash
set -euo pipefail

host="${POSTIZ_HOST:-postiz}"
username="${USERNAME:?USERNAME is required}"
services=()

for service in "$@"; do
  if ! [[ "$service" =~ ^[a-z0-9-]+$ ]]; then
    echo "invalid service name: ${service}" >&2
    exit 2
  fi
  services+=("$service")
done

compose_cmd="docker compose -f /srv/postiz/compose/docker-compose.yml logs --tail=200 -f"
if [ "${#services[@]}" -gt 0 ]; then
  compose_cmd="${compose_cmd} ${services[*]}"
fi

# Why :: -t keeps log streaming interactive; host identity changes after rebuilds.
exec ssh -t \
  -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/dev/null \
  -o LogLevel=ERROR \
  "${username}@${host}" \
  "sudo ${compose_cmd}"
