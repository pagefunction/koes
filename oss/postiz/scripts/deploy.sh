#!/usr/bin/env bash
set -euo pipefail

PACKAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PACKAGE_DIR"

: "${CLOUDFLARE_API_TOKEN:?CLOUDFLARE_API_TOKEN is required}"
: "${CLOUDFLARE_ACCOUNT_ID:?CLOUDFLARE_ACCOUNT_ID is required}"

tunnels="$(curl -fsS -H "Authorization: Bearer ${CLOUDFLARE_API_TOKEN}" \
  "https://api.cloudflare.com/client/v4/accounts/${CLOUDFLARE_ACCOUNT_ID}/cfd_tunnel?is_deleted=false&per_page=100")"
tunnel_id="$(jq -r '.result[] | select(.name == "postiz" and (.deleted_at == null)) | .id' <<< "$tunnels" | head -1)"
if [ -z "$tunnel_id" ]; then
  echo "tunnel 'postiz' not found; run mise run apply first" >&2
  exit 1
fi

token_response="$(curl -fsS -H "Authorization: Bearer ${CLOUDFLARE_API_TOKEN}" \
  "https://api.cloudflare.com/client/v4/accounts/${CLOUDFLARE_ACCOUNT_ID}/cfd_tunnel/${tunnel_id}/token")"
tunnel_token="$(jq -er '.result' <<< "$token_response")"
export CLOUDFLARE_TUNNEL_TOKEN="$tunnel_token"
unset tunnels token_response tunnel_token

ansible-playbook src/ansible/site.yml
