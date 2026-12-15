#!/usr/bin/env bash
set -euo pipefail

: "${APP_HOSTNAME:?APP_HOSTNAME is required}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "Public HTTPS endpoint: https://${APP_HOSTNAME}/"
curl -fsS --max-time 15 -o /dev/null -w 'HTTPS status: %{http_code}\n' "https://${APP_HOSTNAME}/"

exec bash "${SCRIPT_DIR}/remote.sh" /usr/local/lib/postiz/status.sh
