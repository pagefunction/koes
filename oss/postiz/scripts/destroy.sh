#!/usr/bin/env bash
set -euo pipefail

PACKAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PACKAGE_DIR"

cat <<'EOF'
WARNING: destroy removes the Postiz Hetzner server, volume, firewall, Cloudflare
Tunnel, DNS record, and R2 bucket declarations created by this stack. The
Hetzner volume holds PostgreSQL, Temporal, and Redis data. Non-empty R2 buckets
keep their objects because forceDestroy is false, but the Hetzner volume data
can be lost. This is not an update command.
EOF

read -r -p "Type 'destroy postiz' to continue: " answer
if [ "$answer" != "destroy postiz" ]; then
  echo "destroy cancelled"
  exit 1
fi

if ! bash "${PACKAGE_DIR}/scripts/backup.sh"; then
  echo "final backup failed; destroy aborted. Fix the host or preserve data manually before destroying." >&2
  exit 1
fi

read -r -p "Final backup succeeded. Type 'delete infrastructure' to run alchemy destroy: " second
if [ "$second" != "delete infrastructure" ]; then
  echo "destroy cancelled"
  exit 1
fi

pnpm exec alchemy destroy
