| Field | Value |
| --- | --- |
| when | 14-12-2026 02:56 PM UTC / 14-12-2026 08:26 PM IST |
| agent | opencode |
| ask | use ubuntu latest lts |
| did | Moved keyway and rebox Hetzner servers to `ubuntu-26.04`, their cloud-init Tailscale apt source to `resolute`, and the two `oss/` plan docs off `ubuntu-24.04`; dropped the version from the socket-activation comment |
| outcome | Both cloud-inits parse, `oxfmt --check` and typecheck for rebox and keyway pass; not deployed, so no box recreated |
