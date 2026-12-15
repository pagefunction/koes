#!/usr/bin/env bash
# shellcheck disable=SC2016
set -euo pipefail
umask 077

if [ "${POSTIZ_RESTORE_CONFIRM:-}" != "yes" ]; then
  echo "restore requires POSTIZ_RESTORE_CONFIRM=yes; use mise run restore" >&2
  exit 1
fi

stamp="${1:-latest}"
if [ "$stamp" != "latest" ] && ! [[ "$stamp" =~ ^[0-9]{8}T[0-9]{6}Z$ ]]; then
  echo "usage: restore.sh <latest|YYYYMMDDTHHMMSSZ>" >&2
  exit 2
fi

COMPOSE_FILE="${POSTIZ_COMPOSE_FILE:-/srv/postiz/compose/docker-compose.yml}"
CONFIG_DIR="${POSTIZ_CONFIG_DIR:-/srv/postiz/config}"
BACKUP_ENV="${POSTIZ_BACKUP_ENV:-${CONFIG_DIR}/backup.env}"
WORK_ROOT="${POSTIZ_BACKUP_TMP:-/srv/postiz/tmp}"

if ! mountpoint -q /srv/postiz; then
  echo "/srv/postiz is not mounted; refusing to restore" >&2
  exit 1
fi

set -a
# shellcheck disable=SC1090
source "$BACKUP_ENV"
set +a

for key in CLOUDFLARE_ACCOUNT_ID R2_BACKUP_ACCESS_KEY_ID R2_BACKUP_SECRET_ACCESS_KEY; do
  if [ -z "${!key:-}" ]; then
    echo "missing backup setting: ${key}" >&2
    exit 1
  fi
done
R2_BACKUP_BUCKET="${R2_BACKUP_BUCKET:-postiz-backups}"

export RCLONE_CONFIG_POSTIZ_TYPE=s3
export RCLONE_CONFIG_POSTIZ_PROVIDER=Cloudflare
export RCLONE_CONFIG_POSTIZ_ACCESS_KEY_ID="$R2_BACKUP_ACCESS_KEY_ID"
export RCLONE_CONFIG_POSTIZ_SECRET_ACCESS_KEY="$R2_BACKUP_SECRET_ACCESS_KEY"
export RCLONE_CONFIG_POSTIZ_ENDPOINT="https://${CLOUDFLARE_ACCOUNT_ID}.r2.cloudflarestorage.com"
export RCLONE_CONFIG_POSTIZ_REGION=auto

if [ "$stamp" = "latest" ]; then
  stamp="$(rclone lsf --dirs-only "postiz:${R2_BACKUP_BUCKET}/" | sed 's#/$##' | grep -E '^[0-9]{8}T[0-9]{6}Z$' | sort | tail -1)"
  if [ -z "$stamp" ]; then
    echo "no backup found in R2 bucket ${R2_BACKUP_BUCKET}" >&2
    exit 1
  fi
fi

workdir="$(mktemp -d "${WORK_ROOT}/restore.${stamp}.XXXXXX")"
cleanup() {
  rm -rf "$workdir"
}
trap cleanup EXIT

rclone copy "postiz:${R2_BACKUP_BUCKET}/${stamp}" "$workdir"
(
  cd "$workdir"
  sha256sum -c SHA256SUMS
)

compose() {
  docker compose -f "$COMPOSE_FILE" "$@"
}

compose exec -T postiz-postgres pg_restore --list < "${workdir}/postiz.dump" >/dev/null
for dump in "${workdir}"/temporal*.dump; do
  [ -e "$dump" ] || continue
  compose exec -T temporal-postgresql pg_restore --list < "$dump" >/dev/null
done

compose stop postiz temporal-ui temporal-admin-tools temporal temporal-elasticsearch >/dev/null 2>&1 || true

compose exec -T postiz-postgres sh -ec '
  dropdb -U "$POSTGRES_USER" --if-exists --force "$POSTGRES_DB"
  createdb -U "$POSTGRES_USER" "$POSTGRES_DB"
'
compose exec -T postiz-postgres sh -ec '
  pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --exit-on-error
' < "${workdir}/postiz.dump"

for dump in "${workdir}"/temporal*.dump; do
  [ -e "$dump" ] || continue
  db="$(basename "$dump" .dump)"
  compose exec -T -e RESTORE_DB="$db" temporal-postgresql sh -ec '
    dropdb -U "$POSTGRES_USER" --if-exists --force "$RESTORE_DB"
    createdb -U "$POSTGRES_USER" "$RESTORE_DB"
  '
  compose exec -T -e RESTORE_DB="$db" temporal-postgresql sh -ec '
    pg_restore -U "$POSTGRES_USER" -d "$RESTORE_DB" --exit-on-error
  ' < "$dump"
done

compose up -d --remove-orphans --wait --wait-timeout 420
echo "restore ${stamp} complete"
