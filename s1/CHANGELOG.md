# SentinelOne Toolkit changes

## 0.2.0

- Add main-menu option 7, Query library, with eight everyday summaries and nine parameterised investigations. Browse/copy offline, edit typed/escaped parameters and switch Events/Summary views; run via the existing selected-device/time/limit/confirmation workflow.
- Record query purpose, telemetry fields and limitations; add incident-centred UTC windows and catalog/UI/escaping regression tests.

- Add option 6, Event Search across devices, using the supplied Swagger's SDL Long Running Query API instead of deprecated Deep Visibility endpoints.
- Select endpoint UUIDs/accounts, fixed UTC time ranges and raw LOG/S1QL or PowerQuery TABLE queries; browse full event/table details and export JSON/CSV.
- Add Bearer service-token handling, required routing/progress headers, bounded polling, oldest-cursor/exclusive pagination and cleanup limited to owned query jobs. Keep MGMT diagnostics and credentials separate.
- Preserve estimated counts, server warnings/omissions, caps, partial failures and cleanup uncertainty; never treat a pending/error query as an empty success. No endpoint or saved-search actions added.
- Add query schema/lifecycle/security/result/export tests and dedicated documentation; live console validation remains outstanding.

## 0.1.0

- Add `/s1` with masked, memory-only API-token authentication and a verified PowerShell 7.4+ launcher.
- Add token-visible endpoint inventory, offline/outdated agents, active incident details, health signals and reported network-isolation status using only MGMT API v2.1 GET resources.
- Reuse shared menus; add scoped pagination, bounded retries, partial/unknown coverage, response redaction and non-overwriting JSON/CSV exports.
- Clear caches on console changes/disconnect/401; refuse redirects, credentials in URLs and arbitrary API resources. No actions, installation or TLS bypass.
- Add synthetic API/lifecycle/export/assembly tests and the homepage launch command. No live console validation performed.
