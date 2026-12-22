# SentinelOne Toolkit v0.5.0

Read-only SentinelOne export workflows in PowerShell 7.4+, using your console URL and API token. Export raw EDR events through SDL Long Running Query and endpoint/active-threat snapshots through MGMT API v2.1. No SDK, browser login, backend proxy or dependency installation is required.

```powershell
pwsh -NoExit -Command "irm https://tools.d0xd.com/s1/ | iex"
```

The launcher downloads the self-contained toolkit into the current user's local application-data cache and verifies its pinned SHA-256 before executing it. Only code is cached; tokens and API results are not saved there. Review remote scripts before execution. The website endpoint is a PowerShell launcher, not a browser application.

## Connection

Press **C** or select an export while disconnected. Enter the **HTTPS console origin**, such as `https://your-console.sentinelone.net`, without `/web`, API paths, credentials, query strings or fragments. The origin is shown before the masked token prompt. Requests go directly from your machine to that console, not through tools.d0xd.com.

Use a scoped read-only API token with permission to list Agents and Threats for the needed accounts/sites/groups. The client cannot reduce a token's server-side permissions, while MGMT diagnostics expose only **GET `/web/api/v2.1/agents`** and **GET `/web/api/v2.1/threats`**. Event Search separately launches/polls/cleans up owned read-query jobs under `/sdl/v2/api/queries`; it cannot delete arbitrary resources. There are no mitigation, isolation/unisolation, scan, uninstall, remote-shell or other action methods.

The supplied Operations Center help archive confirms that service-user tokens are intended for integrations and inherit their role/scope. Its **Help → API Hub → MGMT API → List of APIs** opens the console's current API documentation and offers `swagger_<version>.json`. A service-user token is preferable to a personal user token for ongoing use; generate/manage it in the console according to your organization's policy. Creating or regenerating tokens is outside this toolkit. Newer GraphQL/UAM and ingestion APIs are separate APIs with potentially different authentication; they are not used for inventory/threat diagnostics. Raw export and preview use SDL Long Running Query with its documented Bearer service token, not GraphQL or ingestion.

Tokens are entered with `Read-Host -AsSecureString` and retained only in the current session. A transient plaintext representation is necessary to construct each HTTPS Authorization header; managed-runtime memory is not guaranteed to be securely wiped. Tokens are never placed in URLs, default client headers, logs, exports or credential files. Disconnect, console replacement and quit dispose the token/client and clear caches; HTTP 401 does likewise. HTTP 403 is resource/scope denial, not proof that all resources are inaccessible. A permission-denied agents connection probe is labelled unverified/limited and still allows trying Threats.

HTTPS uses system certificate validation. Redirects and cookies are disabled: if your console redirects, reconnect with its canonical origin. There is no certificate-validation bypass. SDL HTTP errors expose status/category and bounded, sanitised structured reason strings; request headers and full response bodies are not printed.

## Export menu and controls

The main menu contains four workflows:

| Entry | Output and limits |
| --- | --- |
| 1 — Export raw EDR events to JSON | Stream cursor pages across a fixed interval; optional preview of up to 20 events uses the exact same query, selected UUIDs/accounts and time range. Default lookback is 400 hours. Preview does not establish full-export coverage or create the output files. A separate final confirmation starts the export. |
| 2 — Resume raw EDR export | Select the latest collection manifest, validate prior parts and continue into a new numbered JSON part. Old files remain unchanged; legacy checksum uncertainty requires explicit acceptance. See [resume workflow](RESUME.md). |
| 3 — Export endpoint inventory | Refresh token-visible agents, show collection coverage, then export JSON with native redacted records or CSV summaries. This is a bounded MGMT snapshot, subject to the inventory/threat record limit and collection page cap. |
| 4 — Export active threat data | Refresh unresolved/in_progress incidents and retain unknown statuses for review. Export JSON details/coverage or CSV summaries. This does not collect resolved historical incidents and is subject to the same snapshot limits. |

Standalone offline/outdated, health, isolation, inventory browsing and threat-detail browsing menus have been removed. Device discovery remains available inside raw export; reported health/isolation fields can still be present in inventory records. The shared renderer continues to support arrows/Enter and typed selection. B/Q/Esc/Backspace return; at the main menu they stay there. **Ctrl+C** quits. **C** connects/changes console, **D** disconnects, **S** configures the SDL service token, and **L** sets the MGMT inventory/threat record limit (100–50,000; default 10,000). That limit does not cap raw EDR exports.

Snapshot exports refresh their API collection on each run. Console, collection time, row count, partial coverage and errors are shown before choosing JSON/CSV and a destination. JSON retains native redacted records; CSV contains summary rows. Reported flags remain evidence rather than independent health or isolation verification. Active workflow status is not proof of currently running malware.

Resume is an explicit, confirmed workflow using the latest manifest; it never appends to existing data or automatically restarts a failed query. Time splitting and multi-device queues remain future additions.

## Browser query builder

The [SentinelOne PowerQuery builder](../s1-query/README.md) at `https://tools.d0xd.com/s1-query/` provides the reusable query library, parameter inputs and copy controls locally in the browser, without tokens or API calls. Paste PowerQuery summaries into the SentinelOne console. Raw Events filters can be used in CLI export option 1, where selected device/account scope is added. The standalone CLI query browser is retired; lower-level bounded LOG/PQ helpers remain for compatibility/testing.

## Full raw-query JSON export

Main-menu **1 — Export raw EDR events to JSON** streams all cursor pages to a standard JSON array, rather than exporting only loaded menu rows. Default lookback is **400 hours**; custom UTC bounds and 1–8,760 hour lookbacks are supported. Select the device(s), leave the additional filter blank for all their events or paste an additional raw S1QL filter, then choose All Data or optional EDR field validation (not a product filter) and confirm the exact plan/output path.

This mode has no interactive 10,000-row/50-page/global two-minute cap. It uses a 24-hour overall runtime bound, 120-second per-page polling budget, 1–5,000 records per API page (default 1,000), existing request/response limits and owned-job cleanup. It streams one page at a time; large exports need disk space and may encounter server limits. A companion `.manifest.json` tracks counts, fixed query/scope, status, range evidence and uncertainty. Existing files are not overwritten. See [bulk export workflow and limits](BULK-EXPORT.md).

## Coverage and API failures

Cursor pagination follows only opaque `pagination.nextCursor` values, encoded as query data at the original origin. No arbitrary next-page URL is followed. MGMT snapshot pages are limited to 200 records, with a 250-page ceiling and the chosen record cap. Reported totals, changing totals, duplicate IDs, repeated cursors, missing/malformed pagination, partial-page errors and caps are exposed; incomplete data never becomes a complete empty result.

All inventory is **token-visible scope**, not proof of entire-console coverage. API access may be restricted by roles, accounts, sites, groups, licensing and retention. Pages are sequential and do not form an atomic snapshot. Successful cursor exhaustion applies to that API query and token scope only.

MGMT requests have a 30-second timeout and 8 MiB buffered-response limit; SDL limits are documented separately in the bulk-export guide. HTTP 429/500/502/503/504 responses receive at most two retries with short backoff; Retry-After above 15 seconds stops automatic retry. Failures retain already loaded records and errors. Missing fields or unsupported console/API versions remain explicit; there is no fallback to write methods, GraphQL mutations or credential harvesting.

## Exports

Choose **JSON** for collection metadata, coverage/errors, summary rows and redacted raw record details. **CSV** contains summary rows, console origin, timestamp and completeness; formula-like cells are prefixed with an apostrophe. An empty view may have an empty CSV; use JSON for its coverage metadata.

Files are created without overwriting existing files. Enter a destination or use a timestamped file under the current user's `Random-Toolkits/s1/reports` directory. Unix files are created with user-only read/write permissions; Windows uses the destination's inherited ACLs. Exports can contain sensitive endpoint names, users, addresses and threat command lines; choose an appropriate destination.

Secret-like response fields (tokens/passwords/credentials/license/recovery/private keys) and literal echoes of the session API token are redacted before caching. This is not a guarantee that every sensitive value embedded in arbitrary threat text is removed. No session objects, HTTP authorization headers or API tokens are part of the export schema.

## Maintenance and validation

- `modules/Api.ps1`: origin/token/GET boundary, redaction, retries and collection pagination.
- `modules/Views.ps1`: strict reported-field interpretation, diagnostics and non-overwriting exports.
- `modules/Events.ps1` / `modules/EventMenu.ps1`: SDL query lifecycle, multi-device builder and event/table browsing; see the [query contract and limits](EVENT-SEARCH.md).
- `modules/Resume.ps1`: streamed local validation, checksum/plan verification, part-chain reconstruction and resume UI; see [resume requirements](RESUME.md).
- `modules/Menu.ps1`: export-focused shared menu, connection/cache lifecycle and snapshot export workflows.
- `S1-Toolkit.ps1`: assembled release with the existing Windows menu engine embedded; no runtime source imports.
- `Launch-S1.ps1` / `index.html`: matching launcher with pinned release hash.
- `tests/Sync-S1.ps1`: assembly/version/hash synchronization, included by `Sync-Site.ps1`. S1 files use canonical LF bytes via scoped Git attributes and assembly normalization so checksum verification is stable across Windows/Unix.
- `tests/Test-S1.ps1`: synthetic HTTP handler, auth/redaction/redirect checks, scoped pagination/failures/caps, status interpretation, lifecycle and exports; no console credentials or live API traffic.

Vendor documentation hosts were inaccessible from the development environment. The user-supplied Operations Center help was reviewed offline as reference data, without executing its JavaScript or publishing the archive. Endpoint/header/filter/field conventions were cross-checked against the [maintained SentinelOne v2 integration](https://github.com/demisto/content/tree/master/Packs/SentinelOne/Integrations/SentinelOne-V2). Tests use original synthetic fixtures, not customer records or the supplied documentation archive. No live SentinelOne console/token was available: tenant-version compatibility, actual permissions/rate limits and live update/isolation semantics require validation against the console's MGMT API schema.
