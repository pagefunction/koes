#!/usr/bin/env bash
set -euo pipefail

stamp="${1:-latest}"
if [ "$stamp" != "latest" ] && ! [[ "$stamp" =~ ^[0-9]{8}T[0-9]{6}Z$ ]]; then
  echo "usage: restore.sh <latest|YYYYMMDDTHHMMSSZ>" >&2
  exit 2
fi

cat <<'EOF'
WARNING: restore stops Postiz and Temporal, then replaces the Postiz and Temporal
SQL databases from the selected Cloudflare R2 backup. Current database changes
since that backup are lost. R2 media is not changed.
EOF

read -r -p "Type 'restore postiz' to continue: " answer
if [ "$answer" != "restore postiz" ]; then
  echo "restore cancelled"
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "${SCRIPT_DIR}/remote.sh" env POSTIZ_RESTORE_CONFIRM=yes /usr/local/lib/postiz/restore.sh "$stamp"
