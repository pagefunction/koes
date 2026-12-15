#!/usr/bin/env bash
set -euo pipefail

PACKAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PACKAGE_DIR"

raw_user="${USER:-${USERNAME:-unknown}}"
user_safe="$(printf '%s' "$raw_user" | sed -E 's/[^a-zA-Z0-9_-]+/-/g; s/^-+//; s/-+$//')"
stage="${ALCHEMY_STAGE:-live_${user_safe:-unknown}}"

# Why :: state read --reveal shows the redacted values deliberately; copy them into Infisical, never into Git.
state_json="$(pnpm exec alchemy state read --config stacks/r2-tokens.ts --reveal "postiz-r2-tokens/${stage}/output")"

account_id="$(jq -er '.r2Tokens.accountId' <<< "$state_json")"
media_access_key="$(jq -er '.r2Tokens.media.accessKeyId' <<< "$state_json")"
media_secret_key="$(jq -er '.r2Tokens.media.secretAccessKey.__redacted__' <<< "$state_json")"
backup_access_key="$(jq -er '.r2Tokens.backups.accessKeyId' <<< "$state_json")"
backup_secret_key="$(jq -er '.r2Tokens.backups.secretAccessKey.__redacted__' <<< "$state_json")"

cat <<EOF
CLOUDFLARE_ACCOUNT_ID=${account_id}
CLOUDFLARE_ACCESS_KEY=${media_access_key}
CLOUDFLARE_SECRET_ACCESS_KEY=${media_secret_key}
R2_BACKUP_ACCESS_KEY_ID=${backup_access_key}
R2_BACKUP_SECRET_ACCESS_KEY=${backup_secret_key}
EOF
