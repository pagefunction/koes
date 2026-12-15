#!/usr/bin/env bash
set -uo pipefail

CONFIG_DIR="${POSTIZ_CONFIG_DIR:-/srv/postiz/config}"
BACKUP_MAX_AGE_HOURS="${BACKUP_MAX_AGE_HOURS:-36}"
fail=0

pass() {
  printf 'PASS  %s\n' "$1"
}

warn() {
  printf 'WARN  %s\n' "$1"
}

failed() {
  printf 'FAIL  %s\n' "$1"
  fail=1
}

if mountpoint -q /srv/postiz; then
  pass "/srv/postiz is mounted"
else
  failed "/srv/postiz is not a mountpoint"
fi

expected_containers=(
  postiz
  postiz-postgres
  postiz-redis
  temporal-elasticsearch
  temporal-postgresql
  temporal
  temporal-admin-tools
  temporal-ui
)

for name in "${expected_containers[@]}"; do
  if ! state="$(docker inspect -f '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$name" 2>/dev/null)"; then
    failed "container ${name} is missing"
    continue
  fi
  status="${state%% *}"
  health="${state##* }"
  if [ "$status" != "running" ]; then
    failed "container ${name} status is ${status}"
  elif [ "$health" != "none" ] && [ "$health" != "healthy" ]; then
    failed "container ${name} health is ${health}"
  else
    pass "container ${name} is ${status} (${health})"
  fi
done

if curl -fsS --max-time 10 -o /dev/null http://127.0.0.1:4007/; then
  pass "Postiz local HTTP endpoint responds"
else
  failed "Postiz local HTTP endpoint failed"
fi

if docker exec postiz node -e '
  const req = require("http").get("http://127.0.0.1:3002/health/status", (res) => {
    res.resume();
    process.exit(res.statusCode === 200 ? 0 : 1);
  });
  req.setTimeout(10000, () => process.exit(1));
  req.on("error", () => process.exit(1));
' >/dev/null 2>&1; then
  pass "orchestrator health endpoint reports Temporal connected"
else
  failed "orchestrator health endpoint failed"
fi

configure_rclone() {
  local env_file="$1"
  local remote_name="$2"
  local access_var="$3"
  local secret_var="$4"
  [ -f "$env_file" ] || return 1
  set -a
  # shellcheck disable=SC1090
  source "$env_file"
  set +a
  local access_key="${!access_var:-}"
  local secret_key="${!secret_var:-}"
  [ -n "$access_key" ] && [ -n "$secret_key" ] || return 1
  export "RCLONE_CONFIG_${remote_name}_TYPE=s3"
  export "RCLONE_CONFIG_${remote_name}_PROVIDER=Cloudflare"
  export "RCLONE_CONFIG_${remote_name}_ACCESS_KEY_ID=${access_key}"
  export "RCLONE_CONFIG_${remote_name}_SECRET_ACCESS_KEY=${secret_key}"
  export "RCLONE_CONFIG_${remote_name}_ENDPOINT=https://${CLOUDFLARE_ACCOUNT_ID}.r2.cloudflarestorage.com"
  export "RCLONE_CONFIG_${remote_name}_REGION=auto"
}

if configure_rclone "${CONFIG_DIR}/media.env" POSTIZ_MEDIA MEDIA_R2_ACCESS_KEY_ID MEDIA_R2_SECRET_ACCESS_KEY &&
  rclone lsf --max-depth 1 "postiz_media:${MEDIA_R2_BUCKET:-postiz-media}/" >/dev/null; then
  pass "R2 media bucket is reachable"
else
  failed "R2 media bucket check failed"
fi

BACKUP_STAMP=""
if configure_rclone "${CONFIG_DIR}/backup.env" POSTIZ_BACKUP R2_BACKUP_ACCESS_KEY_ID R2_BACKUP_SECRET_ACCESS_KEY &&
  rclone lsf --dirs-only "postiz_backup:${R2_BACKUP_BUCKET:-postiz-backups}/" >/dev/null; then
  pass "R2 backup bucket is reachable"
  BACKUP_STAMP="$(rclone lsf --dirs-only "postiz_backup:${R2_BACKUP_BUCKET:-postiz-backups}/" | sed 's#/$##' | grep -E '^[0-9]{8}T[0-9]{6}Z$' | sort | tail -1 || true)"
else
  failed "R2 backup bucket check failed"
fi

if [ -n "$BACKUP_STAMP" ]; then
  backup_epoch="$(date -u -d "${BACKUP_STAMP:0:4}-${BACKUP_STAMP:4:2}-${BACKUP_STAMP:6:2} ${BACKUP_STAMP:9:2}:${BACKUP_STAMP:11:2}:${BACKUP_STAMP:13:2}" +%s)"
  age_hours=$(( ($(date -u +%s) - backup_epoch) / 3600 ))
  if [ "$age_hours" -le "$BACKUP_MAX_AGE_HOURS" ]; then
    pass "latest backup ${BACKUP_STAMP} is ${age_hours}h old"
  else
    failed "latest backup ${BACKUP_STAMP} is ${age_hours}h old (limit ${BACKUP_MAX_AGE_HOURS}h)"
  fi
else
  failed "no verified backup found in R2"
fi

for path in /srv/postiz /; do
  usage="$(df -P "$path" | awk 'NR==2 { gsub(/%/, "", $5); print $5 }')"
  if [ -z "$usage" ]; then
    failed "disk usage unavailable for ${path}"
  elif [ "$usage" -ge 95 ]; then
    failed "disk usage for ${path} is ${usage}%"
  elif [ "$usage" -ge 85 ]; then
    warn "disk usage for ${path} is ${usage}%"
  else
    pass "disk usage for ${path} is ${usage}%"
  fi
done

exit "$fail"
