# Postiz

Self-hosted [Postiz](https://github.com/gitroomhq/postiz-app) on one Hetzner Cloud server for all brands. Alchemy provisions the infrastructure, Ansible configures the host, Infisical holds runtime secrets, Cloudflare Tunnel terminates public HTTPS, and Cloudflare R2 stores media and off-server backups.

## Architecture

```text
Internet
  -> Cloudflare DNS + Tunnel (TLS at Cloudflare edge)
  -> cloudflared on Hetzner host
  -> 127.0.0.1:4007 -> Postiz container port 5000
  -> Postiz + PostgreSQL 17 + Redis 7.2 + Temporal 1.28.1
       -> Temporal PostgreSQL 16 + Elasticsearch 7.17.27
       -> Cloudflare R2 bucket postiz-media

Administrator
  -> Tailscale SSH (tag:postiz)
  -> no public SSH or app ports
  -> Ansible over MagicDNS
```

Alchemy creates the server, volume, firewall, R2 buckets, Tunnel, DNS record, and the `postiz-state` state worker. Cloud-init creates the admin user, joins Tailscale with SSH enabled, installs Docker from Docker's apt repository, enables unattended upgrades, sets UFW, and creates `/srv/postiz`. Ansible owns everything after first boot. Administration uses Tailscale SSH; no user SSH public key is stored in `.env`.

Alchemy keeps its default server bootstrap enabled, like `projects/keyway`, so Hetzner does not generate and email a root password. The bootstrap deploy key is not used for admin access and port 22 stays closed on the public interface.

The Hetzner firewall allows inbound UDP `41641` for Tailscale only. UFW denies other inbound traffic. PostgreSQL, Redis, Temporal, Elasticsearch, and the Docker daemon publish no public host ports. Postiz binds `127.0.0.1:4007`; Temporal UI binds `127.0.0.1:8080` for an SSH tunnel.

## Layout

```text
oss/postiz/
├── alchemy.run.ts
├── ansible.cfg
├── package.json
├── tsconfig.json
├── mise.toml
├── .env.schema
├── .env.example
├── plan.md
├── stacks/
│   └── r2-tokens.ts
├── src/
│   ├── infra/
│   │   ├── cloud-init.yaml
│   │   ├── dns.ts
│   │   ├── network.ts
│   │   ├── server.ts
│   │   └── storage.ts
│   └── ansible/
│       ├── inventory.yml
│       ├── site.yml
│       ├── bootstrap.yml
│       ├── docker.yml
│       ├── postiz.yml
│       ├── backup.yml
│       └── roles/
├── compose/
│   ├── docker-compose.yml
│   ├── UPSTREAM.md
│   └── dynamicconfig/development-sql.yaml
└── scripts/
    ├── deploy.sh
    ├── backup.sh
    ├── restore.sh
    ├── status.sh
    ├── r2-tokens-reveal.sh
    ├── logs.sh
    ├── update.sh
    ├── destroy.sh
    ├── remote.sh
    └── host/
```

## Prerequisites

Copy `.env.example` to `.env` and fill it with varlock prompts. `.env` is gitignored and holds deployment credentials only; application runtime secrets live in Infisical.

| Variable | What it is and what value to enter |
| --- | --- |
| `HCLOUD_TOKEN` | Hetzner Cloud API token with read/write access to the project. Alchemy uses it to create the server, volume, and firewall. |
| `CLOUDFLARE_API_TOKEN` | Cloudflare API token scoped to the account with DNS, R2, Tunnel, Workers/state, and API Tokens Write permissions. Alchemy uses it for provisioning and the R2 token stack; `scripts/deploy.sh` uses it to find the `postiz` tunnel and fetch its connector token. |
| `CLOUDFLARE_ACCOUNT_ID` | 32-character hexadecimal Cloudflare account ID from the dashboard. Selects the account for Alchemy providers, the `postiz-state` state worker, R2 buckets, and the Tunnel. |
| `CLOUDFLARE_ZONE` | Root domain managed by Cloudflare, without a trailing dot, for example `example.com`. Must contain both `APP_HOSTNAME` and `MEDIA_HOSTNAME`. |
| `APP_HOSTNAME` | Canonical public Postiz hostname only, without `https://`, port, or path, for example `postiz.example.com`. Used for the Tunnel route, DNS CNAME, OAuth redirects, and app URLs. |
| `MEDIA_HOSTNAME` | Public hostname for the `postiz-media` R2 custom domain only, without `https://`, port, or path, for example `media.example.com`. Must be inside `CLOUDFLARE_ZONE`; becomes `CLOUDFLARE_BUCKET_URL=https://MEDIA_HOSTNAME`. |
| `TAILSCALE_AUTH_KEY` | Tailscale auth key allowed to claim `TAILSCALE_TAG`. Cloud-init uses it once to join the server as `postiz`. Use a tagged ephemeral key; never commit it. |
| `TAILSCALE_TAG` | Tailscale tag including the `tag:` prefix, for example `tag:postiz`. Must be owned in the tailnet policy and claimable by `TAILSCALE_AUTH_KEY`. |
| `USERNAME` | Admin Linux username without spaces, for example `koes`. Cloud-init creates this user with sudo and a locked password; Tailscale SSH allows login as this user from the tailnet; Ansible connects as it over MagicDNS. |
| `INFISICAL_DOMAIN` | Base URL of the Infisical instance including scheme, for example `https://app.infisical.com` for US Cloud. No trailing slash. |
| `INFISICAL_PROJECT_ID` | Infisical project ID from Project Settings. The machine identity must have read access to this project. |
| `INFISICAL_ENV` | Infisical environment slug, not the display name, for example `prod`. `render-env.sh` exports secrets from this environment. |
| `INFISICAL_PATH` | Infisical folder path containing Postiz runtime secrets, with a leading slash, proposed `/postiz`. |
| `INFISICAL_UNIVERSAL_AUTH_CLIENT_ID` | Client ID of the read-only Infisical machine identity using Universal Auth. Ansible stores it on the host with the secret below. |
| `INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET` | Client secret paired with `INFISICAL_UNIVERSAL_AUTH_CLIENT_ID`. Infisical shows it once at creation; it lets `render-env.sh` export runtime secrets. |

Tailnet policy needs `tagOwners` for the tag, `ssh` access for the admin user, and network access to the host. For example:

```json
{
  "grants": [
    {
      "src": ["autogroup:admin"],
      "dst": ["tag:postiz"],
      "ip": ["tcp:22"]
    }
  ],
  "ssh": [
    {
      "action": "accept",
      "src": ["autogroup:admin"],
      "dst": ["tag:postiz"],
      "users": ["<USERNAME>"]
    }
  ],
  "tagOwners": {
    "tag:postiz": ["autogroup:admin"]
  }
}
```

Ansible connects over MagicDNS to host `postiz` as `USERNAME` through Tailscale SSH. If the join fails during cloud-init, use the Hetzner console; the host stays up.

## Runtime secrets in Infisical

Store runtime values under `INFISICAL_PATH`.

Required:

| Variable | What it is |
| --- | --- |
| `POSTGRES_USER` | PostgreSQL role for the Postiz database. Optional; defaults to `postiz`. Created on first database boot. |
| `POSTGRES_DB` | PostgreSQL database name for Postiz. Optional; defaults to `postiz`. Created on first database boot. |
| `POSTGRES_PASSWORD` | Password for `POSTGRES_USER`. Required. `render-env.sh` percent-encodes it inside `DATABASE_URL`. |
| `TEMPORAL_POSTGRES_USER` | PostgreSQL role for Temporal. Optional; defaults to `temporal`. Temporal auto-setup creates its `temporal` and `temporal_visibility` databases. |
| `TEMPORAL_POSTGRES_PASSWORD` | Password for `TEMPORAL_POSTGRES_USER`. Required. Written to both Temporal Postgres and Temporal auto-setup env files. |
| `REDIS_PASSWORD` | Password required by Redis (`requirepass`) and embedded in `REDIS_URL`. Required. |
| `JWT_SECRET` | Long random signing secret for Postiz user sessions. Required. Rotating it invalidates all active sessions. |
| `ENCRYPTION_KEY` | 32 random bytes encoded as base64 (`openssl rand -base64 32`) for encrypting connected channel tokens. Required. Never change it after channels connect. |
| `CLOUDFLARE_ACCOUNT_ID` | Cloudflare account ID used to build the R2 S3 endpoint for both buckets. Required. Same value as the deployment env variable. |
| `CLOUDFLARE_ACCESS_KEY` | Access key ID of the R2 token scoped to `postiz-media` with object read/write permission. Required. |
| `CLOUDFLARE_SECRET_ACCESS_KEY` | Secret access key paired with `CLOUDFLARE_ACCESS_KEY`. Required. |
| `R2_BACKUP_ACCESS_KEY_ID` | Access key ID of the separate R2 token scoped to `postiz-backups` with object read/write permission. Required. |
| `R2_BACKUP_SECRET_ACCESS_KEY` | Secret access key paired with `R2_BACKUP_ACCESS_KEY_ID`. Required. |
| `R2_BACKUP_BUCKET` | Backup bucket name. Optional; defaults to `postiz-backups`. |
| `R2_BACKUP_KEEP_DAILY` | Number of most recent daily backup sets to retain. Optional; defaults to `14`. |
| `R2_BACKUP_KEEP_WEEKLY` | Number of recent ISO weeks whose latest backup set to retain. Optional; defaults to `8`. |
| `R2_BACKUP_KEEP_MONTHLY` | Number of recent months whose latest backup set to retain. Optional; defaults to `6`. |
| `API_LIMIT` | Hourly cap for public API create-post requests. Optional; defaults to `90`. Requests above it return `429`. |

Optional variables; `render-env.sh` writes each to `postiz.env` only when it has a non-empty value:

| Variable | What it is |
| --- | --- |
| `NEXT_PUBLIC_SENTRY_DSN` | Sentry DSN for frontend, backend, and orchestrator error reporting. Leave empty to disable Sentry. |
| `SENTRY_ENVIRONMENT` | Sentry environment label, for example `production`. Used only when the DSN is set. |
| `RESEND_API_KEY` | Resend API key for signup activation, password reset, and notification email. Setting an email provider makes account activation required. |
| `EMAIL_PROVIDER` | Email backend: `resend` (default when email is configured) or `nodemailer`. Set only when using SMTP. |
| `EMAIL_FROM_ADDRESS` | Sender address shown on outgoing Postiz email. |
| `EMAIL_FROM_NAME` | Sender display name shown on outgoing Postiz email. |
| `EMAIL_HOST` | SMTP server hostname for `EMAIL_PROVIDER=nodemailer`. |
| `EMAIL_PORT` | SMTP server port, for example `587` or `465`. |
| `EMAIL_USER` | SMTP username. |
| `EMAIL_PASS` | SMTP password. |
| `EMAIL_SECURE` | `true` for implicit TLS SMTPS, otherwise `false`. |
| `X_API_KEY`, `X_API_SECRET` | X (Twitter) OAuth 1.0 consumer API key and secret from the X developer app. |
| `X_CLIENT_ID`, `X_CLIENT_SECRET` | X OAuth 2.0 client ID and secret from the X developer app. |
| `X_OAUTH_VERSION` | Optional X OAuth version override supported by Postiz. Leave unset unless the X app needs a specific flow. |
| `X_URL` | Optional X API base URL override. Leave unset for the default X API. |
| `LINKEDIN_CLIENT_ID`, `LINKEDIN_CLIENT_SECRET` | LinkedIn OAuth app credentials; also used for LinkedIn Page posting. |
| `REDDIT_CLIENT_ID`, `REDDIT_CLIENT_SECRET` | Reddit OAuth app client ID and secret. |
| `DISCORD_CLIENT_ID`, `DISCORD_CLIENT_SECRET` | Discord OAuth app client ID and secret. |
| `DISCORD_BOT_TOKEN_ID` | Discord bot token when connecting Discord channels through a bot application. |
| `SLACK_ID`, `SLACK_SECRET` | Slack app client ID and client secret. |
| `THREADS_APP_ID`, `THREADS_APP_SECRET` | Threads app ID and secret. |
| `FACEBOOK_APP_ID`, `FACEBOOK_APP_SECRET` | Facebook app ID and secret; also used for Instagram accounts linked through Facebook. |
| `INSTAGRAM_APP_ID`, `INSTAGRAM_APP_SECRET` | Instagram Standalone app ID and secret. |
| `YOUTUBE_CLIENT_ID`, `YOUTUBE_CLIENT_SECRET` | Google OAuth client ID and secret for YouTube. |
| `GOOGLE_GMB_CLIENT_ID`, `GOOGLE_GMB_CLIENT_SECRET` | Google OAuth client ID and secret for Google My Business. Falls back to YouTube credentials when unset. |
| `TIKTOK_CLIENT_ID`, `TIKTOK_CLIENT_SECRET` | TikTok app client ID and secret. |
| `TIKTOK_BUSINESS_CLIENT_ID`, `TIKTOK_BUSINESS_CLIENT_SECRET` | TikTok Business app client ID and secret. |
| `PINTEREST_CLIENT_ID`, `PINTEREST_CLIENT_SECRET` | Pinterest OAuth app client ID and secret. |
| `DRIBBBLE_CLIENT_ID`, `DRIBBBLE_CLIENT_SECRET` | Dribbble OAuth app client ID and secret. |
| `TELEGRAM_TOKEN` | Telegram bot token. |
| `TELEGRAM_BOT_NAME` | Telegram bot username, used when building the Telegram connect flow. |
| `MASTODON_URL` | Base URL of the default Mastodon instance, for example `https://mastodon.social`. |
| `MASTODON_CLIENT_ID`, `MASTODON_CLIENT_SECRET` | Mastodon OAuth app client ID and secret for that instance. |
| `POSTIZ_GENERIC_OAUTH` | Set to `true` to enable generic OIDC sign-in instead of GitHub/Google login. |
| `POSTIZ_OAUTH_URL` | OIDC identity provider base URL. |
| `POSTIZ_OAUTH_AUTH_URL` | OIDC authorization endpoint URL. |
| `POSTIZ_OAUTH_TOKEN_URL` | OIDC token endpoint URL. |
| `POSTIZ_OAUTH_USERINFO_URL` | OIDC userinfo endpoint URL. |
| `POSTIZ_OAUTH_CLIENT_ID` | OIDC client ID issued by the identity provider. |
| `POSTIZ_OAUTH_CLIENT_SECRET` | OIDC client secret issued by the identity provider. |
| `POSTIZ_OAUTH_SCOPE` | OIDC scopes requested, normally `openid profile email`. |
| `NEXT_PUBLIC_POSTIZ_OAUTH_DISPLAY_NAME` | Label shown on the OIDC sign-in button. |
| `NEXT_PUBLIC_POSTIZ_OAUTH_LOGO_URL` | Logo URL shown on the OIDC sign-in button. |
| `OPENAI_API_KEY` | OpenAI API key for Postiz copilot and AI features. Leave empty to disable them. |
| `NEXT_PUBLIC_POLOTNO` | Polotno API key for the in-app image editor. Leave empty to disable it. |

### R2 tokens

The main stack creates the buckets, media custom domain, and CORS rules. A separate stack at `stacks/r2-tokens.ts`, stack name `postiz-r2-tokens`, mints two Cloudflare account API tokens scoped to those buckets with `Workers R2 Storage Bucket Item Read` and `Workers R2 Storage Bucket Item Write`:

| Token | Bucket | Infisical values |
| --- | --- | --- |
| `postiz-media-r2` | `postiz-media` | `CLOUDFLARE_ACCESS_KEY`, `CLOUDFLARE_SECRET_ACCESS_KEY` |
| `postiz-backups-r2` | `postiz-backups` | `R2_BACKUP_ACCESS_KEY_ID`, `R2_BACKUP_SECRET_ACCESS_KEY` |

The token stack uses the `postiz-state` Cloudflare state worker and the same `CLOUDFLARE_API_TOKEN`. R2 derives S3 credentials from the account token: the access key ID is the token ID and the secret access key is the SHA-256 of the token value.

Mint and reveal credentials after the main stack has created the buckets:

```bash
mise run r2-tokens:plan
mise run r2-tokens:apply
mise run r2-tokens:reveal
```

`r2-tokens:reveal` explicitly runs `alchemy state read --reveal` for `postiz-r2-tokens` and prints the five Infisical assignments. Normal deploy output and state inspection keep the secrets redacted. Copy the values into Infisical; never commit them. `mise run r2-tokens:destroy` revokes both tokens, which breaks Postiz uploads and backups until new credentials are minted and updated in Infisical.

Do not create a public-write bucket. Postiz reads media through `https://${MEDIA_HOSTNAME}`. `CLOUDFLARE_BUCKET_URL` has no trailing slash.

### Token encryption

`ENCRYPTION_PROVIDER=local` is enabled from first boot. Back up `ENCRYPTION_KEY` outside the host. Changing or removing it, or downgrading to a release without encryption support, makes connected channel tokens unreadable.

## Provisioning and deployment

```bash
mise run plan              # show main Alchemy diff
mise run apply             # create Hetzner and Cloudflare resources and buckets
mise run r2-tokens:plan    # preview separate R2 token stack
mise run r2-tokens:apply   # mint bucket-scoped R2 tokens
mise run r2-tokens:reveal  # explicitly print credentials for Infisical
mise run deploy            # configure host, fetch secrets, roll out Compose
mise run status            # check public HTTPS and host services
```

`mise run apply` creates the main infrastructure and R2 buckets. Run `mise run r2-tokens:apply` after the buckets exist, copy the `r2-tokens:reveal` values into Infisical, then run `mise run deploy`. Alchemy state lives in the Cloudflare state worker `postiz-state` under two stacks: `postiz` and `postiz-r2-tokens`. `mise run deploy` runs Ansible, looks up the `postiz` tunnel in Cloudflare, fetches its token, installs cloudflared, renders runtime env files from Infisical, validates Compose, pulls pinned images, and waits for the stack.

After the first deploy, open `https://${APP_HOSTNAME}` and register the owner account. `DISABLE_REGISTRATION=true` permits only the first registration. If `RESEND_API_KEY` or another email provider is set, activate the account through the email link; without an email provider Postiz activates accounts automatically.

OAuth apps use the callback shape:

```text
https://${APP_HOSTNAME}/integrations/social/<provider>
```

Keep one canonical hostname. Splitting frontend and backend hostnames breaks the OAuth state cookie.

## Compose differences from upstream

`compose/docker-compose.yml` starts from [gitroomhq/postiz-docker-compose](https://github.com/gitroomhq/postiz-docker-compose) and changes only deployment details:

- Images use exact tags plus digests: Postiz `v2.26.4`, PostgreSQL `17.12-alpine`, Redis `7.2.17`, PostgreSQL `16.16`, Temporal auto-setup `1.28.1`, admin tools `1.28.1-tctl-1.18.4-cli-1.4.1`, Temporal UI `2.34.0`, Elasticsearch `7.17.27`.
- The `spotlight` debug profile is removed because it uses `:latest`.
- Secrets come from root-only env files under `/srv/postiz/config`, rendered from Infisical. No secret is committed.
- Redis requires a password and runs as its `redis` user through `gosu`.
- All state mounts live under `/srv/postiz` on the Hetzner Volume. No named Docker volume stores persistent data on the root disk.
- Postiz binds `127.0.0.1:4007`. Temporal UI binds `127.0.0.1:8080`. Other services have no host ports.
- Services have log rotation (`10m`, 5 files), memory and CPU limits, and restart policies.
- Temporal uses the upstream `dynamicconfig/development-sql.yaml` file.

The upstream app container runs nginx and pm2 as root. That is an upstream image behavior; this deployment does not patch the image.

## Public API and multi-brand use

Base URL:

```text
https://${APP_HOSTNAME}/api/public/v1
```

Create an API key in Postiz under Settings > Developers. Send it as:

```text
Authorization: <api-key>
```

Common endpoints:

| Endpoint | Use |
| --- | --- |
| `GET /integrations` | List connected channels; filter by customer group. |
| `GET /integrations/groups` | List customers/groups. |
| `POST /integrations/connect` | Generate an OAuth connect URL for a provider. |
| `POST /integrations/connect-link` | Generate a one-hour channel connect link. |
| `GET /integrations/settings` | Read posting rules, limits, and provider tool schemas. |
| `POST /posts` | Create `now`, `schedule`, or `draft` posts. |
| `GET /posts` | List posts in a date range. |
| `POST /posts/:id/status` | Move between draft and schedule. |
| `DELETE /posts/:id` | Delete a post and its group. |
| `POST /upload`, `POST /upload-from-url` | Upload media; returns `id` and `path`. |
| `GET /upload/media` | List media in the workspace media library. |
| `GET /analytics/...` | Fetch platform or post analytics. |
| `GET /notifications` | List organization notifications. |

Uploads accept JPEG, PNG, GIF, WebP, AVIF, BMP, TIFF, and MP4. JSON bodies on post routes cap at 50 MB; upload media first and pass `{ "id", "path" }` in the post. Cloudflare Tunnel and proxy request bodies cap around 100 MB; multipart R2 uploads go directly from the browser to R2 and bypass that edge cap.

Create post example:

```json
{
  "type": "schedule",
  "date": "2026-12-20T10:00:00.000Z",
  "shortLink": false,
  "tags": [],
  "posts": [
    {
      "integration": { "id": "<integration-id>" },
      "value": [{ "content": "Post text", "image": [] }],
      "settings": { "__type": "x", "who_can_reply_post": "everyone" }
    }
  ]
}
```

Errors: `400` malformed body, `401` missing or unknown key, `403` wrong organization, `404` unknown resource, `413` oversized JSON body, `429` create-post hourly limit (`API_LIMIT`), `5xx` retry with exponential backoff. Delete responses treat `404` as already gone. Webhooks are configured in Settings > Webhooks and are unrestricted on self-hosted installs; return `2xx` quickly and make receivers idempotent.

One central instance serves all brands. Use organizations, customer groups, and channels for organization, not as a security boundary. Keep brand ownership, approval workflows, content databases, RSS/AI generation, and duplicate checks in the future automation layer. Postiz is the publishing engine and API target.

## Operations

| Command | Behavior |
| --- | --- |
| `mise run plan` | `alchemy plan`. Read-only preview. |
| `mise run apply` | `alchemy deploy`. Apply approved main infrastructure changes. |
| `mise run r2-tokens:plan` | Preview the separate `postiz-r2-tokens` stack. |
| `mise run r2-tokens:apply` | Mint or reconcile bucket-scoped R2 tokens. |
| `mise run r2-tokens:reveal` | Explicitly reveal minted R2 credentials from state for Infisical. |
| `mise run r2-tokens:destroy` | Revoke minted R2 tokens. |
| `mise run deploy` | Ansible host configuration, secret rendering, Compose rollout. |
| `mise run status` | Public HTTPS check plus host mount, container health, orchestrator/Temporal health, R2 access, backup age, and disk checks. |
| `mise run backup` | Run `/usr/local/lib/postiz/backup.sh` over SSH. |
| `mise run restore` | Prompt, then restore `latest` or a chosen timestamp from R2. |
| `mise run logs [service...]` | Follow Compose logs, optionally for chosen services. |
| `mise run update` | Validate pinned image lines, back up, deploy, verify. |
| `mise run destroy` | Require typed confirmation, run final backup, then destroy. |
| `mise run ansible:check` | Ansible syntax check. |
| `mise run compose:check` | Compose validation without host env files. |

Operational scripts use Tailscale SSH over MagicDNS. `POSTIZ_HOST` overrides the host name if needed.

## Backups and recovery

Systemd timer `postiz-backup.timer` runs daily at 02:30 UTC. `backup.sh` dumps Postiz PostgreSQL and Temporal PostgreSQL databases with `pg_dump -Fc`, verifies every archive with `pg_restore --list`, writes `SHA256SUMS`, uploads to `postiz-backups/<UTC timestamp>/`, verifies the upload with `rclone check`, and prunes old copies using the daily/weekly/monthly retention policy.

What lives where:

| Data | Location | Recovery |
| --- | --- | --- |
| Accounts, channels, posts, schedules, settings | Postiz PostgreSQL | Restore `postiz.dump`. |
| Durable Temporal workflow state | Temporal PostgreSQL (`temporal`, `temporal_visibility`) | Restore both dumps. |
| Temporal visibility search index | Elasticsearch volume | Rebuildable; not the source of truth. |
| Sessions, caches, rate limits | Redis volume | Ephemeral; losing it logs users out. |
| Media assets | R2 `postiz-media` | Cloudflare durability plus optional copy to backup bucket. |
| Compose, Ansible, Alchemy code | Git | Reapply from repo. |
| Runtime secrets | Infisical | Keep an offline recovery export. |

Restore:

```bash
mise run restore              # restore latest
mise run restore 20261215T023000Z
```

Restore prompts for `restore postiz`, downloads and checks the archive set, stops Postiz and Temporal, recreates databases, restores dumps, and waits for Compose health. Test restoration against a non-production stack before relying on it.

Server replacement: `mise run apply` creates a new server and reattaches the existing volume; `mise run deploy` mounts it at `/srv/postiz`, writes cloudflared credentials, renders secrets, and restarts Compose. The Cloudflare Tunnel keeps the hostname unchanged. R2 media and backups stay outside the server.

`mise run destroy` requires two typed confirmations. It runs a final backup before calling `alchemy destroy`. Non-empty R2 buckets refuse deletion because `forceDestroy` is false. Deleting the Hetzner volume is destructive and requires explicit confirmation plus the second phrase.

## Upgrades, upstream changes, and rollback

Full baseline, local Compose patch list, tracking sources, and incident steps live in [`compose/UPSTREAM.md`](compose/UPSTREAM.md).

1. Watch Postiz releases and upstream Compose commits. Renovate pull requests only propose image tag/digest changes; production changes only through an explicit `mise run update`.
2. Review release notes, migration notes, new environment variables, and upstream Compose diff. Update `compose/docker-compose.yml`, `scripts/host/render-env.sh` if needed, and `compose/UPSTREAM.md` in one change.
3. Validate locally with `pnpm check`, `pnpm --filter @oss/postiz typecheck`, `mise run compose:check`, and `mise run ansible:check`.
4. Run `mise run update` during a maintenance window. It checks exact image pins, backs up both databases, deploys pinned images, waits for healthchecks, and runs status checks.
5. The Postiz container applies Prisma schema changes with `prisma db push` on startup. Verify login, channels, API, R2 upload, Temporal health, and backups after rollout.
6. Rollback: revert the Compose image pins, then run `mise run restore <pre-upgrade-backup-timestamp>` so the previous image and pre-upgrade databases return together. A container-only downgrade is unsafe after schema changes.

No upstream application source or image is patched. Local changes stay isolated to Compose, Ansible, cloud-init, and scripts; any future upstream code patch needs an entry in `compose/UPSTREAM.md` with its reason.

Do not use `destroy` for upgrades.

## Monitoring

`status.sh` checks local services and public HTTPS. Sentry is optional through `NEXT_PUBLIC_SENTRY_DSN` and `SENTRY_ENVIRONMENT`. No Axiom integration or dataset convention exists in this repo; add it only after choosing a dataset and token path. Container healthchecks and backup failures surface through Docker, systemd, and `mise run status`.

## Costs

Pricing checked 2026-12-15 from Hetzner and Cloudflare public pages; confirm before apply.

| Item | Monthly estimate |
| --- | --- |
| Hetzner CPX32 in `hel1` | €30.49 excl. VAT; confirm primary IPv4 billing at checkout. |
| 50 GB Hetzner Volume | Roughly €2–3 excl. VAT; confirm current volume price. |
| Cloudflare R2 storage | Free tier: 10 GB-month, 1M Class A operations, 10M Class B operations. Beyond that $0.015/GB-month, $4.50/M Class A, $0.36/M Class B. |
| Cloudflare DNS/Tunnel | No extra line item expected. |
| Domain, email, Sentry | Existing or separate. |
| Total | Roughly €33–36/month excl. VAT before optional services. |

Scale by resizing the server after measuring memory pressure, growing the volume in place, and watching R2 storage growth. Media growth affects R2 billing, not server disk.

## Troubleshooting

- **Tailscale join failed:** check the auth key can claim `TAILSCALE_TAG`; use Hetzner console, then rerun `mise run deploy`.
- **`/srv/postiz` not a mountpoint:** check the attached Hetzner Volume and `mise run apply`; Ansible refuses to format disks.
- **Login loops:** verify `FRONTEND_URL`, `MAIN_URL`, and `NEXT_PUBLIC_BACKEND_URL` use `https://${APP_HOSTNAME}` and the app is reached over HTTPS.
- **OAuth connect says invalid state:** confirm the browser uses the canonical hostname and `NEXT_PUBLIC_BACKEND_URL` is `https://${APP_HOSTNAME}/api`.
- **413 or failed upload:** files over the Cloudflare edge limit fail through the tunnel. Use media uploads through Postiz's R2 multipart path or keep files under 100 MB.
- **R2 media 403:** check the custom domain is active, run `mise run r2-tokens:reveal`, and confirm the Infisical keys match the minted `postiz-media-r2` token.
- **Tailscale SSH denied:** check the tailnet policy has the `ssh` rule for `USERNAME` and `dst: tag:postiz`; plain network grants alone do not authorize Tailscale SSH.
- **Postgres or Temporal password mismatch after changing Infisical:** changing the env value does not change an existing database user's password; rotate the database password first or recreate the database from backup.
- **Backup status fails:** run `mise run logs` and check `journalctl -u postiz-backup.service` on the host.
