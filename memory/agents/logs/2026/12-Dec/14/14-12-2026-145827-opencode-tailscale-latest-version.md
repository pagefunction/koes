| Field | Value |
| --- | --- |
| when | 14-12-2026 02:58 PM UTC / 14-12-2026 08:28 PM IST |
| agent | opencode |
| ask | also use latest version for tailscale |
| did | Kept the unpinned apt install and added `tailscale set --auto-update` to the keyway and rebox cloud-init `runcmd`, right after the tailnet join, with a why comment |
| outcome | Both cloud-inits parse and `oxfmt --check` passes; no version pin exists, so first boot installs latest stable and auto-update keeps it there |
