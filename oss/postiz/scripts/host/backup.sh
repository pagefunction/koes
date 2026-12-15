#!/usr/bin/env bash
# shellcheck disable=SC2016
set -euo pipefail
umask 077

COMPOSE_FILE="${POSTIZ_COMPOSE_FILE:-/srv/postiz/compose/docker-compose.yml}"
CONFIG_DIR="${POSTIZ_CONFIG_DIR:-/srv/postiz/config}"
BACKUP_ENV="${POSTIZ_BACKUP_ENV:-${CONFIG_DIR}/backup.env}"
WORK_ROOT="${POSTIZ_BACKUP_TMP:-/srv/postiz/tmp}"

if ! mountpoint -q /srv/postiz; then
  echo "/srv/postiz is not mounted; refusing to run backup" >&2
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
R2_BACKUP_KEEP_DAILY="${R2_BACKUP_KEEP_DAILY:-14}"
R2_BACKUP_KEEP_WEEKLY="${R2_BACKUP_KEEP_WEEKLY:-8}"
R2_BACKUP_KEEP_MONTHLY="${R2_BACKUP_KEEP_MONTHLY:-6}"

export RCLONE_CONFIG_POSTIZ_TYPE=s3
export RCLONE_CONFIG_POSTIZ_PROVIDER=Cloudflare
export RCLONE_CONFIG_POSTIZ_ACCESS_KEY_ID="$R2_BACKUP_ACCESS_KEY_ID"
export RCLONE_CONFIG_POSTIZ_SECRET_ACCESS_KEY="$R2_BACKUP_SECRET_ACCESS_KEY"
export RCLONE_CONFIG_POSTIZ_ENDPOINT="https://${CLOUDFLARE_ACCOUNT_ID}.r2.cloudflarestorage.com"
export RCLONE_CONFIG_POSTIZ_REGION=auto

compose() {
  docker compose -f "$COMPOSE_FILE" "$@"
}

stamp="$(date -u +%Y%m%dT%H%M%SZ)"
workdir="$(mktemp -d "${WORK_ROOT}/backup.${stamp}.XXXXXX")"
cleanup() {
  rm -rf "$workdir"
}
trap cleanup EXIT

compose exec -T postiz-postgres sh -ec 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "${workdir}/postiz.dump"
compose exec -T postiz-postgres pg_restore --list < "${workdir}/postiz.dump" >/dev/null

for db in temporal temporal_visibility; do
  exists="$(compose exec -T temporal-postgresql sh -ec "psql -U \"\$POSTGRES_USER\" -d postgres -tAc \"SELECT 1 FROM pg_database WHERE datname = '${db}'\"" | tr -d '[:space:]')"
  if [ "$exists" = "1" ]; then
    compose exec -T temporal-postgresql sh -ec "pg_dump -U \"\$POSTGRES_USER\" -d '${db}' -Fc" > "${workdir}/${db}.dump"
    compose exec -T temporal-postgresql pg_restore --list < "${workdir}/${db}.dump" >/dev/null
  fi
done

if [ ! -s "${workdir}/temporal.dump" ]; then
  echo "temporal database dump is missing; refusing to upload incomplete backup" >&2
  exit 1
fi

(
  cd "$workdir"
  sha256sum ./*.dump > SHA256SUMS
)

remote="postiz:${R2_BACKUP_BUCKET}/${stamp}"
rclone copy "$workdir" "$remote"
rclone check "$workdir" "$remote"

existing="$(rclone lsf --dirs-only "postiz:${R2_BACKUP_BUCKET}/" | sed 's#/$##' | grep -E '^[0-9]{8}T[0-9]{6}Z$' | sort || true)"
stale="$(printf '%s\n' "$existing" | python3 -c '
import datetime
import sys

stamps = [line.strip() for line in sys.stdin if line.strip()]
keep_daily, keep_weekly, keep_monthly = (int(value) for value in sys.argv[1:4])
keep = set()

if keep_daily > 0:
    keep.update(stamps[-keep_daily:])

weeks = {}
months = {}
for stamp in stamps:
    moment = datetime.datetime.strptime(stamp, "%Y%m%dT%H%M%SZ")
    weeks[moment.strftime("%G-W%V")] = stamp
    months[moment.strftime("%Y-%m")] = stamp

if keep_weekly > 0:
    for week in sorted(weeks)[-keep_weekly:]:
        keep.add(weeks[week])
if keep_monthly > 0:
    for month in sorted(months)[-keep_monthly:]:
        keep.add(months[month])

for stamp in stamps:
    if stamp not in keep:
        print(stamp)
' "$R2_BACKUP_KEEP_DAILY" "$R2_BACKUP_KEEP_WEEKLY" "$R2_BACKUP_KEEP_MONTHLY")"

if [ -n "$stale" ]; then
  while IFS= read -r old; do
    if [ -n "$old" ]; then
      rclone purge "postiz:${R2_BACKUP_BUCKET}/${old}"
    fi
  done <<< "$stale"
fi

echo "backup ${stamp} uploaded and verified (${remote})"
