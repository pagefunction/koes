# Postiz self-host on Hetzner

Status: **implemented locally, architecture approved, not deployed or provisioned.** This file records the Phase 2 design for `oss/postiz/`. No cloud resources have been created or changed. Run `mise run plan` and review it before any `mise run apply`.

|  |  |
| --- | --- |
| What | One central self-hosted Postiz instance for all brands: Postiz, PostgreSQL, Redis, and Temporal on a single Hetzner Cloud server, media in Cloudflare R2, secrets in Infisical. |
| Why | Keep curation, publishing, and brand ownership in our infrastructure; Postiz is the publishing engine, not the content database or editor. |
| Where | `oss/postiz/` in the koes repo. Not `projects/`, not `infra/`. |
| How | Alchemy provisions Hetzner and Cloudflare resources. Cloud-init handles first boot. Ansible handles ongoing host configuration, Compose deployment, and backups. |
| Who | One administrator over Tailscale. Public users reach only the canonical HTTPS app URL through Cloudflare Tunnel. |
| Docs | [Postiz self-host](https://docs.postiz.com/self-host/installation/overview), [R2 configuration](https://docs.postiz.com/self-host/configuration/r2.md), [configuration reference](https://docs.postiz.com/self-host/configuration/reference.md), [upstream Compose](https://github.com/gitroomhq/postiz-docker-compose), [Alchemy](https://alchemy.run/), [Postiz API](https://docs.postiz.com/public-api/introduction.md). |

## Shape

```text
Internet
  -> Cloudflare DNS + Tunnel (TLS at Cloudflare edge)
  -> cloudflared on Hetzner host
  -> 127.0.0.1:5000 (Postiz image's bundled nginx)
  -> Postiz container -> Postiz PostgreSQL, Redis, Temporal
                         -> Temporal PostgreSQL + Elasticsearch
                         -> Cloudflare R2 bucket postiz-media

Administrator
  -> Tailscale (tag:postiz)
  -> SSH closed on public interface
  -> Ansible over tailnet; no public SSH on the host
```

Public ingress on the Hetzner firewall is only Tailscale WireGuard UDP `41641`. If Cloudflare Tunnel is used, no public HTTP or HTTPS port is open. UFW mirrors that policy on the host. PostgreSQL, Redis, Temporal, Elasticsearch, and the Docker daemon never publish host ports.

## Decisions

**Infrastructure stack.** `oss/postiz/alchemy.run.ts` defines one stack named `postiz`. It merges `Hetzner.providers()` and `Cloudflare.providers()` and uses `Cloudflare.state({ workerName: "postiz-state" })`. Resource names are stable: server `postiz`, volume `postiz-data`, firewall `postiz`, buckets `postiz-media` and `postiz-backups`, tunnel `postiz`, and DNS record name `APP_HOSTNAME`.

**Server.** `Hetzner.Server("postiz")` uses `serverType: "cpx32"` (4 vCPU, 8 GB RAM), `image: "ubuntu-24.04"`, `location: "hel1"`, and the dedicated firewall. Cloud-init joins Tailscale with `tailscale up --ssh`; admin access uses Tailscale SSH and ACL `ssh` rules, with no user SSH public key in `.env`. The server keeps Alchemy's default bootstrap so Hetzner does not email a root password; the bootstrap key is not used for admin login. Existing keyway and rebox use `ubuntu-26.04`; the task requires 24.04 and this plan keeps that requirement.

**Volume.** `Hetzner.Volume("postiz-data")` is 50 GB ext4 in `hel1`. A `Hetzner.VolumeAttachment` attaches it to the server with `automount: false`. Ansible mounts it by filesystem UUID at `/srv/postiz`. Alchemy creates and formats the volume once; Ansible never runs `mkfs`. The mount role asserts the expected Hetzner `scsi-0HC_Volume_*` device exists and already carries ext4, then mounts it with fstab or a systemd mount unit. Deployment and status scripts fail if `/srv/postiz` is not a mountpoint. Server replacement keeps the volume.

**Public edge.** `Cloudflare.Tunnel.Tunnel("postiz")` owns the origin ingress and `Cloudflare.DNS.Record` creates a proxied CNAME for `APP_HOSTNAME` to `<tunnelId>.cfargotunnel.com`. Ansible installs pinned `cloudflared` and writes its token from a root-only file with `no_log`. The tunnel routes only `APP_HOSTNAME` to `http://127.0.0.1:5000`; every other hostname returns 404. The Postiz image already runs nginx on port 5000, so no second reverse proxy runs on the host. A Cloudflare Tunnel keeps the hostname stable when the server is replaced.

**R2 media.** Bucket `postiz-media` gets a public custom domain `MEDIA_HOSTNAME` through the Cloudflare `Bucket` resource, with `publicAccess` off. Postiz code sets `ACL: 'public-read'` on uploads; R2 ignores object ACLs, so public reads require that custom domain. CORS allows only the canonical app origin, with `GET`, `POST`, `HEAD`, `PUT`, and `DELETE`, the headers and exposed headers from the Postiz R2 guide, and max age 3600. Upload credentials are a bucket-scoped R2 API token with object read/write, kept in Infisical. The bucket is not publicly writable. `CLOUDFLARE_BUCKET_URL` is `https://MEDIA_HOSTNAME` with no trailing slash because Postiz appends `/filename`.

**Backup storage.** Bucket `postiz-backups` stays private and has no public domain. A separate Alchemy stack at `stacks/r2-tokens.ts` (stack name `postiz-r2-tokens`, same `postiz-state` state worker) mints both bucket-scoped R2 API tokens with read/write permissions through `Cloudflare.ApiToken.AccountApiToken`. R2 S3 credentials derive as token ID for the access key and SHA-256 of the token value for the secret. The stack returns the secrets as `Redacted` state values; `mise run r2-tokens:reveal` explicitly reads them with `alchemy state read --reveal` for copying into Infisical. Both buckets use `forceDestroy: false`, so a mistaken destroy fails on non-empty buckets instead of deleting data.

**Secrets split.** varlock `.env` holds deployment bootstrap values only: Hetzner and Cloudflare credentials, Tailscale auth key, `USERNAME`, `APP_HOSTNAME`, `MEDIA_HOSTNAME`, Cloudflare zone, Tailscale tag, and the Infisical machine identity plus project/environment/path. Runtime secrets live in Infisical at the configured path (proposed `/postiz`): Postiz PostgreSQL password, Temporal PostgreSQL password, Redis password, `JWT_SECRET`, `ENCRYPTION_KEY`, media and backup R2 credentials, social provider credentials, optional email and Sentry settings, and `API_LIMIT`. The R2 credentials come from the separate token stack and `r2-tokens:reveal`. Ansible fetches the Infisical values on the host with the read-only machine identity and writes root-only env files under `/srv/postiz/config`. No production secret belongs in Git, committed Compose, Alchemy outputs, cloud-init logs, Ansible output, or command arguments.

**Compose.** Start from the official `postiz-docker-compose` topology and copy `docker-compose.yaml` plus `dynamicconfig/development-sql.yaml` into `compose/`. Keep the baseline and local patch list in `compose/UPSTREAM.md` so upgrades stay reviewable. Services stay: `postiz`, `postiz-postgres`, `postiz-redis`, `temporal-elasticsearch`, `temporal-postgresql`, `temporal`, `temporal-admin-tools`, and `temporal-ui`. Drop the `spotlight` debug profile because it uses `:latest` and production does not need it. No upstream source or image is patched; deployment changes stay in Compose, Ansible, cloud-init, and scripts. Upgrades are manual: review releases and upstream diffs, update pinned tags/digests with a backup, and roll back by reverting pins and restoring the pre-upgrade database dump.

Pin exact image versions and digests. Postiz is `ghcr.io/gitroomhq/postiz-app:v2.26.4`. Upstream uses `postgres:17-alpine`, `redis:7.2`, `postgres:16`, `temporalio/auto-setup:1.28.1`, `temporalio/admin-tools:1.28.1-tctl-1.18.4-cli-1.4.1`, `temporalio/ui:2.34.0`, and `elasticsearch:7.17.27`; implementation resolves exact patch tags and digests instead of shipping floating tags.

Stateful bind mounts live on `/srv/postiz`: `postgres`, `temporal-postgres`, `temporal-elasticsearch`, `redis`, `postiz/config`, and `postiz/uploads`. `postiz/uploads` remains as an unused fallback path because media storage is R2. Compose files and `dynamicconfig` live under `/srv/postiz/compose` and come from Git. Named Docker volumes on the root disk are not used for state that must survive server replacement.

Compose changes the upstream file only where production requires it: env files come from Infisical-rendered files on disk, Redis requires a password, Postiz binds only to `127.0.0.1:5000`, stateful mounts point at `/srv/postiz`, every service gets log rotation and memory limits for an 8 GB host, Temporal UI binds loopback only, and unused host port mappings are removed. Healthchecks, restart policies, private networks, and service dependency order stay from upstream.

**Postiz configuration.** Required runtime values in the Postiz env file: `MAIN_URL=https://APP_HOSTNAME`, `FRONTEND_URL=https://APP_HOSTNAME`, `NEXT_PUBLIC_BACKEND_URL=https://APP_HOSTNAME/api`, `BACKEND_INTERNAL_URL=http://localhost:3000`, `DATABASE_URL`, `REDIS_URL`, `JWT_SECRET`, `TEMPORAL_ADDRESS=temporal:7233`, `IS_GENERAL=true`, `RUN_CRON=true`, `DISABLE_REGISTRATION=true`, `STORAGE_PROVIDER=cloudflare`, `CLOUDFLARE_ACCOUNT_ID`, `CLOUDFLARE_ACCESS_KEY`, `CLOUDFLARE_SECRET_ACCESS_KEY`, `CLOUDFLARE_BUCKETNAME=postiz-media`, `CLOUDFLARE_BUCKET_URL=https://MEDIA_HOSTNAME`, `CLOUDFLARE_REGION=auto`, `ENCRYPTION_PROVIDER=local`, and `ENCRYPTION_KEY`. Set `API_LIMIT` from Infisical, defaulting to 90 rather than upstream Compose's 30, because central automation drives the API.

`DISABLE_REGISTRATION=true` allows only the first owner registration and closes signup afterward; generic OIDC still bypasses that guard if enabled later. The owner registers first, then adds channels. Multi-brand use happens in one organization with customer groups and channel separation. Ownership and approval rules stay in the future automation layer because customer groups are not a hard security boundary.

OAuth redirect URIs are always `https://APP_HOSTNAME/integrations/social/<provider>`. Social provider keys live in Infisical and stay optional until the corresponding developer app is registered. Token encryption is enabled from the first boot, so no migration workflow is needed. Keep `ENCRYPTION_KEY` backed up and never rotate or remove it after channels connect; Postiz cannot read encrypted tokens after a key change or a downgrade to an older release.

## Verified upstream details

| Fact | Consequence |
| --- | --- |
| Latest stable release checked 2026-12-15 is `v2.26.4`, published 2026-12-11 as a security update. | Pin this release and review release notes before any bump. |
| Temporal is required since Postiz `v2.12.0`. | Keep the official Temporal stack and back up its PostgreSQL database. |
| One Postiz container serves frontend, backend, orchestrator, and bundled nginx on port 5000. | Only one origin upstream and one hostname are needed. |
| Container startup runs `prisma db push` through `pnpm run pm2-run` before starting processes. | Upgrades apply schema changes automatically; backup before every upgrade and verify health after. |
| Postiz reads `FRONTEND_URL`, `MAIN_URL`, `NEXT_PUBLIC_BACKEND_URL`, `BACKEND_INTERNAL_URL`, `DATABASE_URL`, `REDIS_URL`, `JWT_SECRET`, `STORAGE_PROVIDER`, and `TEMPORAL_ADDRESS`; config checker also validates URL shape. | Render all required URLs and secrets on deploy; no trailing slash on any URL variable. |
| R2 client uses endpoint `https://CLOUDFLARE_ACCOUNT_ID.r2.cloudflarestorage.com`, region from `CLOUDFLARE_REGION`, and appends filenames to `CLOUDFLARE_BUCKET_URL`. | Use `auto` region, account ID, bucket name, public custom domain URL without trailing slash. |
| R2 upload code sets `ACL: public-read`; R2 ignores ACLs. | Public read comes from the R2 custom domain; keep writes private. |
| R2 multipart uploads use presigned URLs direct from the browser to R2. | R2 CORS must allow the canonical app origin and the documented headers. |
| Cloudflare proxy and Tunnel request body limit is about 100 MB. | Simple uploads above that limit fail through the edge; multipart R2 uploads bypass the edge limit. Document this in uploads troubleshooting. |
| Docs warn against split frontend and backend hostnames because OAuth state lives in a session cookie. | Use one canonical hostname for UI and API. |
| Public API self-hosted base is `/api/public/v1` with `Authorization: <api key>`. Rate limit applies to create-post calls. | Document API usage and set `API_LIMIT` deliberately. |
| Sentry env is `NEXT_PUBLIC_SENTRY_DSN` plus `SENTRY_ENVIRONMENT`. | Optional Sentry needs only these values from Infisical. |
| No Axiom integration or dataset convention exists in this repo. | Do not add an observability stack. Add Axiom only after an explicit dataset and token convention is chosen. |

## Host bootstrap and Ansible

Cloud-init handles only first boot. It creates the admin user with a locked password, disables password auth and root login, installs base packages (`ca-certificates`, `curl`, `ufw`, `python3`), enables unattended security upgrades with automatic reboot at 04:00, installs Tailscale through its official installer, joins with the tagged auth key, hostname `postiz`, and `--ssh`, installs Docker Engine and the Compose plugin from Docker's official apt repository, and creates `/srv/postiz` as an empty mountpoint. The Tailscale auth key is written to a root-only temporary file, read by the join command, and removed; it is not echoed into logs. No Postiz, Infisical, or OAuth secret enters cloud-init.

Ansible in `src/ansible/` follows keyway and rebox conventions: `ansible.cfg`, inventory host `postiz` resolved over MagicDNS, `ansible_user` from varlock `.env`, `become: true`, and roles under `src/ansible/roles`. Playbooks can be split as `bootstrap.yml`, `docker.yml`, `postiz.yml`, and `backup.yml` with `site.yml` importing them, matching the requested operational boundaries. Roles handle base hardening, UFW state, Docker maintenance, volume assertions and mount, Tailscale checks, cloudflared installation and service, Postiz directories, Infisical fetch and env rendering, Compose validation and rollout, backup timer, and status script. Every role must be safe to rerun.

The volume role does not format disks. It finds the attached Hetzner volume device, checks `blkid` reports ext4, mounts by UUID at `/srv/postiz`, sets `root:root` ownership, and creates data directories with `0700` or service-specific ownership. If the device is missing or has no ext4 filesystem, the role fails before Compose starts. A systemd mount dependency keeps Docker from starting containers against an empty root-disk directory when the volume is absent.

Ansible fetches runtime secrets with the Infisical CLI installed from the existing repository pattern. It stores the machine identity credential in `/etc/postiz/infisical.env` with mode `0600`, runs `infisical export` with `umask 077` into `/srv/postiz/config/postiz.env` and `/srv/postiz/config/infra.env`, and never logs command output. The Postiz env file keeps `no_log` on every task that touches it. Compose receives only file paths and non-secret names on the command line.

## Backups and recovery

A systemd timer runs the backup script daily. It dumps both `postiz-postgres` and `temporal-postgresql` with `pg_dump -Fc`, checks each archive with `pg_restore --list`, writes a SHA-256 manifest, and uploads the archive set to `postiz-backups` through an S3-compatible client using the backup-only R2 credentials. Initial retention: 14 daily, 8 weekly, and 6 monthly copies. Confirm the retention values before apply. Backup failure logs a non-secret error and leaves the previous copies intact.

Postiz PostgreSQL holds accounts, channels, posts, schedules, and settings. Temporal PostgreSQL holds durable workflow state and history. Temporal Elasticsearch holds visibility data and can be rebuilt, so it is not the source of truth. Redis holds sessions, caches, and rate-limit state; losing it logs users out and drops ephemeral counters but does not lose published content. Media lives in `postiz-media` R2. The Alchemy stack, Compose files, and Ansible roles live in Git; secrets live in Infisical and should have an offline recovery export.

`restore.sh` stops the Postiz and Temporal containers, restores both PostgreSQL dumps into clean databases, restarts Compose, and verifies health and API access. Test the restore in a non-production stack before treating disaster recovery as complete. Server replacement runs `mise run apply` to create a new server and reattach the same volume, then `mise run deploy` to mount `/srv/postiz`, fetch secrets from Infisical, relink cloudflared, and bring Compose up. R2 media and backups survive because they are outside the server.

`mise run destroy` wraps Alchemy destroy with a typed confirmation and a data-retention warning. It runs a final backup first and refuses to proceed without explicit confirmation. It is never part of `update`. Non-empty R2 buckets stay protected by `forceDestroy: false`; deleting the Hetzner volume or emptying buckets requires a separate manual action after confirmation.

## Operations and API docs

Mise tasks in `oss/postiz/mise.toml`:

| Task | Behavior |
| --- | --- |
| `plan` | Run `alchemy plan` and show the diff. No changes. |
| `apply` | Run `alchemy deploy` after approval. Provision or reconcile infrastructure only. |
| `deploy` | Run Ansible to configure the host, mount storage, fetch secrets, and roll out Compose. |
| `status` | Check mountpoint, volume, Docker, container health, Postiz HTTPS, Temporal health, R2 connectivity, backup age, and disk usage. |
| `backup` | Run the backup script with archive verification and upload. |
| `restore` | Run the documented restore procedure with an explicit confirmation. |
| `logs` | Show Compose logs for a chosen service or all services. |
| `update` | Controlled manual upgrade: verify pinned version, take a backup, pull images, roll out, and verify health. |
| `destroy` | Guarded teardown with explicit confirmation and data-loss warning. |

`scripts/status.sh` checks Postiz over the public canonical URL, the container health checks, the orchestrator health endpoint inside the Postiz container, R2 connectivity with a small object write/read/delete against the media bucket or a signed request, volume mount status, disk usage, and the age of the latest verified backup. It prints no secret values.

The README documents API usage for the future central automation layer: base URL `https://APP_HOSTNAME/api/public/v1`, API key from Settings > Developers in the `Authorization` header, endpoints for integrations, groups/customers, posts, media uploads, analytics, and webhooks, `API_LIMIT` error 429 behavior, retries for 5xx, and the MIME and 50 MB JSON limits. It also documents OAuth callback URLs, customer-group limits, backup and restore steps, upgrade and rollback, server replacement, troubleshooting, and scaling.

## Cost estimate

Pricing checked 2026-12-15 from Hetzner and Cloudflare public pages; confirm at checkout before apply.

| Item | Estimate |
| --- | --- |
| CPX32 in `hel1` | €30.49/month excl. VAT per Hetzner price API. Confirm primary IPv4 billing at checkout. |
| 50 GB Hetzner Volume | Roughly €2–3/month at current per-GB volume pricing; confirm in Hetzner console. |
| Cloudflare R2 `postiz-media` and `postiz-backups` | Free tier covers initial use: 10 GB-month storage, 1M Class A operations, 10M Class B operations. Beyond that $0.015/GB-month, $4.50 per million Class A, $0.36 per million Class B. |
| Cloudflare DNS/Tunnel | Existing Cloudflare account; no extra line item expected. |
| Domain, email, Sentry, social APIs | Existing or pay-as-you-go; not created by this stack. |
| Total | Roughly €33–36/month excl. VAT before optional Sentry/email and before any R2 or volume overage. |

Scaling options: bump the server type after measuring memory pressure (Postiz, Temporal, Elasticsearch, and Postgres share 8 GB); grow the Hetzner Volume in place without replacing it; move Postgres or Temporal PostgreSQL off-box only if load warrants the extra operational cost. Media growth affects R2 cost, not server disk.

## Risks and limits

- Cloudflare Tunnel's request body cap affects simple uploads over the edge limit of about 100 MB. R2 multipart uploads bypass it; document the limit.
- Upstream Compose tracks `:latest` and is not tagged with each Postiz release. Review the upstream diff and Postiz release notes on every update; do not auto-upgrade production.
- The upstream Postiz image starts nginx and pm2 as root. A non-root container would require a custom image; avoid that unless upstream changes. Postgres, Redis, and Temporal keep their upstream users.
- R2 S3 credentials come from the separate `postiz-r2-tokens` stack and live redacted in Cloudflare state; `mise run r2-tokens:reveal` is the explicit handoff to Infisical. Destroying that stack revokes the credentials.
- Customer groups and channels are product features, not tenant isolation. Keep brand ownership and approval rules in the automation layer.
- `ENCRYPTION_KEY` is unrecoverable if lost. Back it up outside the host and avoid downgrading after encryption is enabled.
- The upstream `dynamicconfig/development-sql.yaml` includes a dev-only visibility setting. Keep the upstream file for now; revisit only if Temporal visibility load becomes a problem.
- The `infra/` stack uses `koes-state`; `oss/postiz/` uses its own `postiz-state` Cloudflare state worker. Do not mix commands between stacks or share stages across environments.
- No production apply or live validation has run yet. Phase 3 validates locally; Phase 5 runs live checks only after approval.

## Build order

1. Scaffold `oss/postiz/` with package metadata, varlock schema/example, mise tasks, and Alchemy modules (`network`, `server`, `storage`, `dns`, `alchemy.run.ts`) using the existing beta.88 provider pins and exact workspace dependencies.
2. Copy upstream Compose and `dynamicconfig`, resolve exact image tags and digests, add the documented production changes, and validate with `docker compose config`.
3. Add cloud-init, Ansible inventory/config/roles/playbooks, and scripts for deploy, backup, restore, status, logs, update, and destroy.
4. Write README covering architecture, prerequisites, secrets, OAuth callbacks, API usage, operations, upgrade, rollback, server replacement, cost, and troubleshooting.
5. Run formatting, lint, typecheck, Ansible syntax check, and Compose validation. No apply, deploy, or destroy until an explicit production approval.

Required inputs before `mise run apply`: `APP_HOSTNAME`, `MEDIA_HOSTNAME`, Cloudflare zone and API credentials with API Tokens Write, Hetzner credentials, `USERNAME`, Tailscale auth key allowed to claim `tag:postiz` plus ACL `ssh` and network updates for admin access, Infisical machine identity and project/environment/path with populated secrets, confirmed volume size, confirmed backup retention, and a decision on optional Sentry or Axiom integration. R2 tokens are minted by `mise run r2-tokens:apply` after the main stack creates the buckets and copied into Infisical from `mise run r2-tokens:reveal`.
