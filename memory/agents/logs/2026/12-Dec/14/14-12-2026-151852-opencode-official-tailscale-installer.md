| Field | Value |
| --- | --- |
| when | 14-12-2026 03:18 PM UTC / 14-12-2026 08:48 PM IST |
| agent | opencode |
| ask | Use the official Tailscale installer instead of apt, because apt gave 1.102.3 |
| did | Replaced keyway's `apt.sources` plus embedded PGP key and `tailscale` package entry with `curl -fsSL https://tailscale.com/install.sh \| sh` as the first `runcmd` item |
| outcome | File drops from 118 to 61 lines, parses, `oxfmt --check` passes; Tailscale repo index confirms 1.106.5 as latest for resolute; rebox untouched |
