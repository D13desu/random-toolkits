# SentinelOne Toolkit changes

## 0.1.0

- Add `/s1` with masked, memory-only API-token authentication and a verified PowerShell 7.4+ launcher.
- Add token-visible endpoint inventory, offline/outdated agents, active incident details, health signals and reported network-isolation status using only MGMT API v2.1 GET resources.
- Reuse shared menus; add scoped pagination, bounded retries, partial/unknown coverage, response redaction and non-overwriting JSON/CSV exports.
- Clear caches on console changes/disconnect/401; refuse redirects, credentials in URLs and arbitrary API resources. No actions, installation or TLS bypass.
- Add synthetic API/lifecycle/export/assembly tests and the homepage launch command. No live console validation performed.
