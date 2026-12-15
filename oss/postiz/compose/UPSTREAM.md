# Upstream baseline and local Compose patches

This folder copies the official [postiz-docker-compose](https://github.com/gitroomhq/postiz-docker-compose) topology and applies deployment-only changes. Keep this page current whenever the upstream baseline or local patches change.

## Pinned baseline

| Item | Baseline |
| --- | --- |
| Upstream Compose repo | `gitroomhq/postiz-docker-compose` |
| Upstream Compose commit | `dd4969e5e694cd009619a0d53cff14c21104580b` (2026-07-30) |
| Postiz app image | `ghcr.io/gitroomhq/postiz-app:v2.26.4` released 2026-12-11 (security update) |
| Temporal config | `dynamicconfig/development-sql.yaml` copied verbatim from the same upstream commit |
| Configuration reference | [docs.postiz.com configuration reference](https://docs.postiz.com/self-host/configuration/reference) |

The upstream file is a moving source that uses `:latest` and hardcoded credentials. This deployment never deploys the upstream file directly.

## Local patches

Every change below is intentional. Anything not listed should match upstream or be added to this list during review.

| Area | Local change | Why |
| --- | --- | --- |
| Image versions | Exact tags plus `@sha256:` digests for Postiz, PostgreSQL, Redis, Temporal, admin tools, UI, and Elasticsearch. | Reproducible deploys; no floating `:latest`. |
| Debug profile | Removed the `spotlight` service and profile. | It uses `:latest` and production does not need it. |
| Secrets | Services use `env_file` files under `/srv/postiz/config`, rendered from Infisical. | No credentials in Git or Compose. |
| Networks and ports | `name: postiz`; explicit network names; Postiz binds `127.0.0.1:4007:5000`; Temporal UI binds `127.0.0.1:8080`; Temporal gRPC host port removed. | Internal services stay private; Tunnel reaches only local nginx. |
| Storage | All stateful bind mounts point at `/srv/postiz/...` on the Hetzner Volume; named volumes removed. | Data survives server replacement. |
| Redis | Requires `REDIS_PASSWORD`, runs `gosu redis redis-server --appendonly yes --requirepass`. | Private network with authentication and non-root Redis process. |
| Resource controls | Added log rotation, memory and CPU limits, and `no-new-privileges` on Postiz. | Protect the 8 GB host and bound disk/log growth. |
| App env | MySQL/Stripe/deprecated compatibility keys omitted; Postiz env comes from Infisical. | Keep runtime config explicit and current. |
| Shared env | Temporal uses its own `temporal.env` with `POSTGRES_USER` and `POSTGRES_PWD`. | Separates Temporal credentials from app credentials. |

No upstream application source or container image is patched. If a future release needs a code patch, first prefer an environment variable or Compose override, then document the patch here with the upstream issue or PR link; a forked image is the last resort and must be pinned by digest with its build source recorded.

## Tracking upstream releases

Watch [gitroomhq/postiz-app releases](https://github.com/gitroomhq/postiz-app/releases) and [postiz-docker-compose commits](https://github.com/gitroomhq/postiz-docker-compose/commits/main). Renovate can open pull requests for image tags or digests in `compose/docker-compose.yml`; a Renovate PR is only a candidate change, never a production deployment. Production changes only when you explicitly run `mise run update`.

For each candidate, fetch the upstream files and review the delta:

```bash
curl -fsSL https://raw.githubusercontent.com/gitroomhq/postiz-docker-compose/main/docker-compose.yaml -o /tmp/postiz-compose-upstream.yaml
diff -u /tmp/postiz-compose-upstream.yaml compose/docker-compose.yml

curl -fsSL https://raw.githubusercontent.com/gitroomhq/postiz-app/v2.26.4/.env.example -o /tmp/postiz-env-example
```

Review:

- Postiz release notes, especially security notices, breaking changes, and database migration steps.
- New or renamed environment variables against the [configuration reference](https://docs.postiz.com/self-host/configuration/reference).
- New or changed services, healthchecks, volumes, ports, or dependency versions in upstream Compose.
- Migration guide changes if Temporal, Prisma, or volume layout changes.
- Secret encryption compatibility before downgrading or enabling new token encryption fields.

## Upgrade procedure

1. Update image tags and digests in `compose/docker-compose.yml`, resolve digests with `docker buildx imagetools inspect <image:tag>`, and update `compose/UPSTREAM.md` in the same change.
2. Carry any new upstream environment variables into `scripts/host/render-env.sh` and the Infisical variable docs. Add new secrets to Infisical before deploying.
3. Validate locally:
   ```bash
   pnpm check
   pnpm --filter @oss/postiz typecheck
   mise run compose:check
   mise run ansible:check
   ```
4. Review and merge the change through the normal branch and pull request flow. Do not update production from CI.
5. During a maintenance window run:
   ```bash
   mise run update
   ```
   `update.sh` verifies every image line has an exact tag and digest, runs `backup.sh` and records its timestamp, runs Ansible to render secrets and pull/roll out the pinned images, waits for healthchecks, and runs `status.sh`. Keep the printed pre-upgrade backup timestamp for rollback.
6. Verify after rollout:
   - `mise run status` passes.
   - `mise run logs postiz` shows startup without migration errors.
   - Owner login works, existing channels and scheduled posts are visible.
   - Public API responds with an existing API key.
   - A media upload reaches `postiz-media` through R2.
   - Temporal UI/health reports workflows and the backup timer still fires.

Postiz applies Prisma schema changes with `prisma db push` during container startup (`pnpm run pm2-run`). Check that the new release still uses that startup path. There is no separate migration command in this deployment.

## Rollback and patches during an incident

A container image rollback alone is unsafe after `prisma db push` changes the schema. Restore the pre-upgrade database dump and run the previous image pins together:

1. Revert `compose/docker-compose.yml` to the previous release pins.
2. Identify the pre-upgrade backup timestamp printed by `mise run update` (or list backups in R2).
3. Run `mise run restore <timestamp>` with the reverted Compose file. The restore script downloads and verifies the archive, recreates the databases, restores the dumps, and starts the reverted stack.
4. Run `mise run status` and `mise run logs postiz`.

If a release only changed application code and its notes confirm no schema or data migration, reverting the pins and running `mise run deploy` may avoid a database restore, but restoring the pre-upgrade dump remains the safe path. Do not rotate `ENCRYPTION_KEY` or downgrade across a release that changed encrypted token format without checking release notes.
