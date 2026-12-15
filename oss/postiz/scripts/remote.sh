#!/usr/bin/env bash
set -euo pipefail

host="${POSTIZ_HOST:-postiz}"
username="${USERNAME:?USERNAME is required}"

if [ "$#" -eq 0 ]; then
  echo "usage: remote.sh <command...>" >&2
  exit 2
fi

printf -v remote_cmd '%q ' "$@"
# Why :: The host is reproducible and its SSH identity changes after server replacement.
exec ssh \
  -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/dev/null \
  -o LogLevel=ERROR \
  "${username}@${host}" \
  "sudo ${remote_cmd% }"
