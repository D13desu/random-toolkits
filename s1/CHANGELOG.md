# SentinelOne Toolkit changes

## 0.3.1

- Stop adding the unverified i.scheme predicate to EDR bulk exports; label scheme=edr correctly as field validation rather than product/data-source selection.
- Surface bounded, redacted structured SDL HTTP error reasons and validation fields in search/export errors, with accurate 400/401/403/429 categories. Never dump raw bodies, headers/input objects or non-JSON responses; no automatic widening/retry.
- Add synthetic error-envelope, redaction, control-character, truncation, lifecycle and schema-only regression tests. The reported customer HTTP 400 cause still requires its server reason for confirmation.

## 0.3.0

- Add main-menu raw-query JSON export with a default 400-hour lookback, custom UTC bounds, All Data/explicit EDR filtering, configurable page size and final plan confirmation.
- Stream native redacted LogEvent records to a standard JSON array until an empty cursor page; remove interactive row/page caps for this mode, with bounded runtime/requests and existing owned-query cleanup.
- Preserve partial/cancelled output and non-overwriting owner-only exports with a completion manifest, range/count/paging uncertainty and progress. No automatic resume or ambiguous-launch retry.
- Add synthetic multi-page/over-cap/partial/cancellation/redaction/filesystem and declined-confirmation checks. Native API/live console export validation remains outstanding.

## 0.2.0

- Keep live Event Search and JSON/CSV exports in CLI option 6; provide reusable PowerQuery templates separately in the local browser builder at `/s1-query/`, without a CLI library menu.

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
