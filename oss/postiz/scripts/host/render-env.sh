#!/usr/bin/env bash
set -euo pipefail
umask 077

CONFIG_DIR="${POSTIZ_CONFIG_DIR:-/srv/postiz/config}"
INFISICAL_FILE="${POSTIZ_INFISICAL_ENV_FILE:-/etc/postiz/infisical.env}"
APP_HOSTNAME="${POSTIZ_APP_HOSTNAME:?POSTIZ_APP_HOSTNAME is required}"
MEDIA_HOSTNAME="${POSTIZ_MEDIA_HOSTNAME:?POSTIZ_MEDIA_HOSTNAME is required}"

# Why :: Infisical owns runtime secrets; only this controller reads them here.
set -a
# shellcheck disable=SC1090
source "$INFISICAL_FILE"
set +a

export INFISICAL_DISABLE_UPDATE_CHECK=true
export INFISICAL_TOKEN
INFISICAL_TOKEN="$(infisical login --method=universal-auth --silent --plain)"

export_args=(
  "--projectId=${INFISICAL_PROJECT_ID}"
  "--env=${INFISICAL_ENV}"
  "--path=${INFISICAL_SECRET_PATH}"
  "--format=dotenv-eval"
)
if infisical secrets-manager secrets export --help >/dev/null 2>&1; then
  exported="$(infisical secrets-manager secrets export "${export_args[@]}")"
else
  exported="$(infisical export "${export_args[@]}")"
fi
eval "$exported"
unset exported INFISICAL_TOKEN

require_key() {
  local key="$1"
  if [ -z "${!key:-}" ]; then
    echo "missing Infisical secret: ${key}" >&2
    exit 1
  fi
}

for key in \
  POSTGRES_PASSWORD \
  TEMPORAL_POSTGRES_PASSWORD \
  REDIS_PASSWORD \
  JWT_SECRET \
  ENCRYPTION_KEY \
  CLOUDFLARE_ACCOUNT_ID \
  CLOUDFLARE_ACCESS_KEY \
  CLOUDFLARE_SECRET_ACCESS_KEY \
  R2_BACKUP_ACCESS_KEY_ID \
  R2_BACKUP_SECRET_ACCESS_KEY; do
  require_key "$key"
done

POSTGRES_USER="${POSTGRES_USER:-postiz}"
POSTGRES_DB="${POSTGRES_DB:-postiz}"
TEMPORAL_POSTGRES_USER="${TEMPORAL_POSTGRES_USER:-temporal}"
API_LIMIT="${API_LIMIT:-90}"
R2_BACKUP_BUCKET="${R2_BACKUP_BUCKET:-postiz-backups}"
R2_BACKUP_KEEP_DAILY="${R2_BACKUP_KEEP_DAILY:-14}"
R2_BACKUP_KEEP_WEEKLY="${R2_BACKUP_KEEP_WEEKLY:-8}"
R2_BACKUP_KEEP_MONTHLY="${R2_BACKUP_KEEP_MONTHLY:-6}"

urlencode() {
  python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$1"
}

write_env_file() {
  local dest="$1"
  local tmp
  tmp="$(mktemp "${dest}.XXXXXX")"
  cat > "$tmp"
  chmod 0600 "$tmp"
  mv "$tmp" "$dest"
}

install -d -m 0700 "$CONFIG_DIR"

{
  echo "MAIN_URL=https://${APP_HOSTNAME}"
  echo "FRONTEND_URL=https://${APP_HOSTNAME}"
  echo "NEXT_PUBLIC_BACKEND_URL=https://${APP_HOSTNAME}/api"
  echo "BACKEND_INTERNAL_URL=http://localhost:3000"
  echo "DATABASE_URL=postgresql://$(urlencode "$POSTGRES_USER"):$(urlencode "$POSTGRES_PASSWORD")@postiz-postgres:5432/$(urlencode "$POSTGRES_DB")"
  echo "REDIS_URL=redis://:$(urlencode "$REDIS_PASSWORD")@postiz-redis:6379"
  echo "TEMPORAL_ADDRESS=temporal:7233"
  echo "IS_GENERAL=true"
  echo "RUN_CRON=true"
  echo "DISABLE_REGISTRATION=true"
  echo "STORAGE_PROVIDER=cloudflare"
  echo "CLOUDFLARE_ACCOUNT_ID=${CLOUDFLARE_ACCOUNT_ID}"
  echo "CLOUDFLARE_ACCESS_KEY=${CLOUDFLARE_ACCESS_KEY}"
  echo "CLOUDFLARE_SECRET_ACCESS_KEY=${CLOUDFLARE_SECRET_ACCESS_KEY}"
  echo "CLOUDFLARE_BUCKETNAME=postiz-media"
  echo "CLOUDFLARE_BUCKET_URL=https://${MEDIA_HOSTNAME}"
  echo "CLOUDFLARE_REGION=auto"
  echo "ENCRYPTION_PROVIDER=local"
  echo "ENCRYPTION_KEY=${ENCRYPTION_KEY}"
  echo "API_LIMIT=${API_LIMIT}"

  for key in \
    NEXT_PUBLIC_SENTRY_DSN \
    SENTRY_ENVIRONMENT \
    RESEND_API_KEY \
    EMAIL_PROVIDER \
    EMAIL_FROM_ADDRESS \
    EMAIL_FROM_NAME \
    EMAIL_HOST \
    EMAIL_PORT \
    EMAIL_USER \
    EMAIL_PASS \
    EMAIL_SECURE \
    X_API_KEY \
    X_API_SECRET \
    X_OAUTH_VERSION \
    X_CLIENT_ID \
    X_CLIENT_SECRET \
    X_URL \
    LINKEDIN_CLIENT_ID \
    LINKEDIN_CLIENT_SECRET \
    REDDIT_CLIENT_ID \
    REDDIT_CLIENT_SECRET \
    DISCORD_CLIENT_ID \
    DISCORD_CLIENT_SECRET \
    DISCORD_BOT_TOKEN_ID \
    SLACK_ID \
    SLACK_SECRET \
    THREADS_APP_ID \
    THREADS_APP_SECRET \
    FACEBOOK_APP_ID \
    FACEBOOK_APP_SECRET \
    INSTAGRAM_APP_ID \
    INSTAGRAM_APP_SECRET \
    YOUTUBE_CLIENT_ID \
    YOUTUBE_CLIENT_SECRET \
    GOOGLE_GMB_CLIENT_ID \
    GOOGLE_GMB_CLIENT_SECRET \
    TIKTOK_CLIENT_ID \
    TIKTOK_CLIENT_SECRET \
    TIKTOK_BUSINESS_CLIENT_ID \
    TIKTOK_BUSINESS_CLIENT_SECRET \
    PINTEREST_CLIENT_ID \
    PINTEREST_CLIENT_SECRET \
    DRIBBBLE_CLIENT_ID \
    DRIBBBLE_CLIENT_SECRET \
    TELEGRAM_TOKEN \
    TELEGRAM_BOT_NAME \
    MASTODON_URL \
    MASTODON_CLIENT_ID \
    MASTODON_CLIENT_SECRET \
    POSTIZ_GENERIC_OAUTH \
    POSTIZ_OAUTH_URL \
    POSTIZ_OAUTH_AUTH_URL \
    POSTIZ_OAUTH_TOKEN_URL \
    POSTIZ_OAUTH_USERINFO_URL \
    POSTIZ_OAUTH_CLIENT_ID \
    POSTIZ_OAUTH_CLIENT_SECRET \
    POSTIZ_OAUTH_SCOPE \
    NEXT_PUBLIC_POSTIZ_OAUTH_DISPLAY_NAME \
    NEXT_PUBLIC_POSTIZ_OAUTH_LOGO_URL \
    OPENAI_API_KEY \
    NEXT_PUBLIC_POLOTNO; do
    value="${!key:-}"
    if [ -n "$value" ]; then
      printf '%s=%s\n' "$key" "$value"
    fi
  done
} | write_env_file "${CONFIG_DIR}/postiz.env"

write_env_file "${CONFIG_DIR}/postgres.env" <<EOF
POSTGRES_USER=${POSTGRES_USER}
POSTGRES_PASSWORD=${POSTGRES_PASSWORD}
POSTGRES_DB=${POSTGRES_DB}
EOF

write_env_file "${CONFIG_DIR}/temporal-postgres.env" <<EOF
POSTGRES_USER=${TEMPORAL_POSTGRES_USER}
POSTGRES_PASSWORD=${TEMPORAL_POSTGRES_PASSWORD}
EOF

write_env_file "${CONFIG_DIR}/temporal.env" <<EOF
POSTGRES_USER=${TEMPORAL_POSTGRES_USER}
POSTGRES_PWD=${TEMPORAL_POSTGRES_PASSWORD}
EOF

write_env_file "${CONFIG_DIR}/redis.env" <<EOF
REDIS_PASSWORD=${REDIS_PASSWORD}
EOF

write_env_file "${CONFIG_DIR}/media.env" <<EOF
CLOUDFLARE_ACCOUNT_ID=${CLOUDFLARE_ACCOUNT_ID}
MEDIA_R2_ACCESS_KEY_ID=${CLOUDFLARE_ACCESS_KEY}
MEDIA_R2_SECRET_ACCESS_KEY=${CLOUDFLARE_SECRET_ACCESS_KEY}
MEDIA_R2_BUCKET=postiz-media
EOF

write_env_file "${CONFIG_DIR}/backup.env" <<EOF
CLOUDFLARE_ACCOUNT_ID=${CLOUDFLARE_ACCOUNT_ID}
R2_BACKUP_ACCESS_KEY_ID=${R2_BACKUP_ACCESS_KEY_ID}
R2_BACKUP_SECRET_ACCESS_KEY=${R2_BACKUP_SECRET_ACCESS_KEY}
R2_BACKUP_BUCKET=${R2_BACKUP_BUCKET}
R2_BACKUP_KEEP_DAILY=${R2_BACKUP_KEEP_DAILY}
R2_BACKUP_KEEP_WEEKLY=${R2_BACKUP_KEEP_WEEKLY}
R2_BACKUP_KEEP_MONTHLY=${R2_BACKUP_KEEP_MONTHLY}
EOF

echo "Postiz runtime environment files rendered in ${CONFIG_DIR}"
