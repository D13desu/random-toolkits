# SentinelOne Toolkit v0.3.10

Read-only SentinelOne **MGMT API v2.1** diagnostics in PowerShell 7.4+, using your console URL and API token. No SDK, browser login, backend proxy or dependency installation is required. **Option 6 adds [Event Search across devices](EVENT-SEARCH.md)** using the SDL Long Running Query API.

```powershell
pwsh -NoExit -Command "irm https://tools.d0xd.com/s1/ | iex"
```

The launcher downloads the self-contained toolkit into the current user's local application-data cache and verifies its pinned SHA-256 before executing it. Only code is cached; tokens and API results are not saved there. Review remote scripts before execution. The website endpoint is a PowerShell launcher, not a browser application.

## Connection

Press **C** or select a view while disconnected. Enter the **HTTPS console origin**, such as `https://your-console.sentinelone.net`, without `/web`, API paths, credentials, query strings or fragments. The origin is shown before the masked token prompt. Requests go directly from your machine to that console, not through tools.d0xd.com.

Use a scoped read-only API token with permission to list Agents and Threats for the needed accounts/sites/groups. The client cannot reduce a token's server-side permissions, while MGMT diagnostics expose only **GET `/web/api/v2.1/agents`** and **GET `/web/api/v2.1/threats`**. Event Search separately launches/polls/cleans up owned read-query jobs under `/sdl/v2/api/queries`; it cannot delete arbitrary resources. There are no mitigation, isolation/unisolation, scan, uninstall, remote-shell or other action methods.

The supplied Operations Center help archive confirms that service-user tokens are intended for integrations and inherit their role/scope. Its **Help → API Hub → MGMT API → List of APIs** opens the console's current API documentation and offers `swagger_<version>.json`. A service-user token is preferable to a personal user token for ongoing use; generate/manage it in the console according to your organization's policy. Creating or regenerating tokens is outside this toolkit. Newer GraphQL/UAM and ingestion APIs are separate APIs with potentially different authentication; they are not used for inventory/threat diagnostics. Option 6 uses SDL Long Running Query with its documented Bearer service token, not GraphQL or ingestion.

Tokens are entered with `Read-Host -AsSecureString` and retained only in the current session. A transient plaintext representation is necessary to construct each HTTPS Authorization header; managed-runtime memory is not guaranteed to be securely wiped. Tokens are never placed in URLs, default client headers, logs, exports or credential files. Disconnect, console replacement and quit dispose the token/client and clear caches; HTTP 401 does likewise. HTTP 403 is resource/scope denial, not proof that all resources are inaccessible. A permission-denied agents connection probe is labelled unverified/limited and still allows trying Threats.

HTTPS uses system certificate validation. Redirects and cookies are disabled: if your console redirects, reconnect with its canonical origin. There is no certificate-validation bypass. SDL HTTP errors expose status/category and bounded, sanitised structured reason strings; request headers and full response bodies are not printed.

## Diagnostics and controls

All views use the toolkit's shared arrow/Enter menu, search, pagination and row-only repainting. Typed selection remains available. B/Q/Esc/Backspace return; at the main menu they stay there. **Ctrl+C** quits. **D** disconnects at the main menu; in diagnostic views it shows scope/coverage. **S** configures the separate/reused Event Search service token. **L** changes the maximum loaded records per resource (100–50,000; default 10,000) and clears cached data.

| View | Evidence and limits |
| --- | --- |
| Endpoint inventory | Computer, account/site/group, OS, agent version, activity/update/retirement flags and last-active timestamp, with redacted record details. |
| Offline and outdated agents | Explicit `isActive=false` and/or `isUpToDate=false`; explicitly decommissioned/uninstalled agents excluded. Unknown flags are counted across the entire loaded API dataset, not silently treated as healthy or offline. No version-order guessing or last-seen threshold is used. |
| Active threat incidents | Requests `incidentStatuses=unresolved,in_progress`. Resolved incidents are excluded locally; unknown statuses stay visible for review. Shows endpoint, workflow/mitigation status, verdict, classification, timestamps, hashes/path and complete redacted details. An unresolved incident can be mitigated already; it does not prove currently running malware. |
| Agent health signals | Reported activity, infection, active-threat count, operational state, scan state and user actions needed. These are reported signals, not an independently verified endpoint-health certificate. |
| Event Search across devices | Select 1–20 endpoint UUIDs/accounts, a fixed time range and a LOG or PowerQuery TABLE query. Browse/export results with explicit limits, polling and owned-job cleanup. See [Event Search](EVENT-SEARCH.md). |
| Full raw-query JSON export | Stream raw LOG cursor pages to JSON with a companion completion manifest; default 400-hour range, no interactive row/page cutoff. See [bulk export](BULK-EXPORT.md). |
| Network isolation status | `networkQuarantineEnabled` and `networkStatus` shown separately, alongside management activity. A disconnected network/isolation signal is distinct from an inactive management connection; flags do not independently prove network enforcement. Transitions/unknown values remain visible in raw details. |

Canonical boolean values (including literal true/false strings seen in some responses) are interpreted explicitly. Missing/unrecognized values are UNKNOWN. Unknown retirement state does not become an affirmative “not retired.” Unknown response fields are retained in redacted details instead of guessed.

Select a record for details. **R** refreshes its underlying API collection; otherwise agent views share the same in-memory snapshot to avoid duplicate calls. Threats use a separate snapshot. Source console and collection UTC time are always visible. **E** exports the diagnostic dataset, **including rows hidden by the screen text filter**.

## Browser query builder

The [SentinelOne PowerQuery builder](../s1-query/README.md) at `https://tools.d0xd.com/s1-query/` provides the reusable query library, parameter inputs and copy controls locally in the browser, without tokens or API calls. Paste a generated query into SentinelOne Event Search, or into CLI option **6** using PowerQuery TABLE mode (Events filters use LOG mode). The CLI keeps live Event Search, scoped device/time selection, details and JSON/CSV exports; it has no separate library submenu.

## Full raw-query JSON export

Main-menu **7 — Export raw event query to JSON** streams all cursor pages to a standard JSON array, rather than exporting only loaded menu rows. Default lookback is **400 hours**; custom UTC bounds and 1–8,760 hour lookbacks are supported. Select the device(s), leave the additional filter blank for all their events or paste an additional raw S1QL filter, then choose All Data or optional EDR field validation (not a product filter) and confirm the exact plan/output path.

This mode has no interactive 10,000-row/50-page/global two-minute cap. It uses a 24-hour overall runtime bound, 120-second per-page polling budget, up to 500 records per API page (default 200), existing request/response limits and owned-job cleanup. It streams one page at a time; large exports need disk space and may encounter server limits. A companion `.manifest.json` tracks counts, fixed query/scope, status, range evidence and uncertainty. Existing files are not overwritten. See [bulk export workflow and limits](BULK-EXPORT.md).

## Coverage and API failures

Cursor pagination follows only opaque `pagination.nextCursor` values, encoded as query data at the original origin. No arbitrary next-page URL is followed. Pages are limited to 200 records, with a 250-page ceiling and the chosen record cap. Reported totals, changing totals, duplicate IDs, repeated cursors, missing/malformed pagination, partial-page errors and caps are exposed; incomplete data never becomes a complete empty result.

All inventory is **token-visible scope**, not proof of entire-console coverage. API access may be restricted by roles, accounts, sites, groups, licensing and retention. Pages are sequential and do not form an atomic snapshot. Successful cursor exhaustion applies to that API query and token scope only.

Each request has a 30-second timeout and 8 MiB buffered-response limit. HTTP 429/500/502/503/504 responses receive at most two retries with short backoff; Retry-After above 15 seconds stops automatic retry. Failures retain already loaded records and errors. Missing fields or unsupported console/API versions remain explicit; there is no fallback to write methods, GraphQL mutations or credential harvesting.

## Exports

Choose **JSON** for collection metadata, coverage/errors, summary rows and redacted raw record details. **CSV** contains summary rows, console origin, timestamp and completeness; formula-like cells are prefixed with an apostrophe. An empty view may have an empty CSV; use JSON for its coverage metadata.

Files are created without overwriting existing files. Enter a destination or use a timestamped file under the current user's `Random-Toolkits/s1/reports` directory. Unix files are created with user-only read/write permissions; Windows uses the destination's inherited ACLs. Exports can contain sensitive endpoint names, users, addresses and threat command lines; choose an appropriate destination.

Secret-like response fields (tokens/passwords/credentials/license/recovery/private keys) and literal echoes of the session API token are redacted before caching. This is not a guarantee that every sensitive value embedded in arbitrary threat text is removed. No session objects, HTTP authorization headers or API tokens are part of the export schema.

## Maintenance and validation

- `modules/Api.ps1`: origin/token/GET boundary, redaction, retries and collection pagination.
- `modules/Views.ps1`: strict reported-field interpretation, diagnostics and non-overwriting exports.
- `modules/Events.ps1` / `modules/EventMenu.ps1`: SDL query lifecycle, multi-device builder and event/table browsing; see the [query contract and limits](EVENT-SEARCH.md).
- `modules/Menu.ps1`: shared-menu adapter, connection/cache lifecycle and views.
- `S1-Toolkit.ps1`: assembled release with the existing Windows menu engine embedded; no runtime source imports.
- `Launch-S1.ps1` / `index.html`: matching launcher with pinned release hash.
- `tests/Sync-S1.ps1`: assembly/version/hash synchronization, included by `Sync-Site.ps1`. S1 files use canonical LF bytes via scoped Git attributes and assembly normalization so checksum verification is stable across Windows/Unix.
- `tests/Test-S1.ps1`: synthetic HTTP handler, auth/redaction/redirect checks, scoped pagination/failures/caps, status interpretation, lifecycle and exports; no console credentials or live API traffic.

Vendor documentation hosts were inaccessible from the development environment. The user-supplied Operations Center help was reviewed offline as reference data, without executing its JavaScript or publishing the archive. Endpoint/header/filter/field conventions were cross-checked against the [maintained SentinelOne v2 integration](https://github.com/demisto/content/tree/master/Packs/SentinelOne/Integrations/SentinelOne-V2). Tests use original synthetic fixtures, not customer records or the supplied documentation archive. No live SentinelOne console/token was available: tenant-version compatibility, actual permissions/rate limits and live update/isolation semantics require validation against the console's MGMT API schema.
