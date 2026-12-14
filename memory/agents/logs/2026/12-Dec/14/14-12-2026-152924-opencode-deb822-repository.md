| Field | Value |
| --- | --- |
| when | 14-12-2026 03:29 PM UTC / 14-12-2026 08:59 PM IST |
| agent | opencode |
| ask | ansible reports apt_repository is deprecated in the keyway role |
| did | Swapped it for `deb822_repository` (signed_by URL, `install_python_debian: true`) and dropped the now-redundant `get_url` key task |
| outcome | Syntax check passes with the deprecation warning gone; role writes `/etc/apt/sources.list.d/infisical.sources` and `/etc/apt/keyrings/infisical.asc` |
