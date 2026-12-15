#!/usr/bin/env bash
set -euo pipefail

PACKAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
compose_file="${PACKAGE_DIR}/compose/docker-compose.yml"

bad=0
while IFS= read -r line; do
  if [[ "$line" =~ :latest(@|$|[[:space:]]) ]] || [[ ! "$line" =~ @sha256:[0-9a-f]{64}$ ]]; then
    echo "$line"
    bad=1
  fi
done < <(grep -E '^[[:space:]]+image:' "$compose_file")

if [ "$bad" -ne 0 ]; then
  echo "Compose images must use an exact tag plus sha256 digest" >&2
  exit 1
fi

bash "${PACKAGE_DIR}/scripts/backup.sh"
echo "pre-upgrade backup complete; keep the backup timestamp above for rollback"
bash "${PACKAGE_DIR}/scripts/deploy.sh"
bash "${PACKAGE_DIR}/scripts/status.sh"
