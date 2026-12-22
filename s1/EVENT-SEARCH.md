# Event Search — SentinelOne Toolkit 0.2.0

The main-menu query browser is retired in 0.4.0. Event Search now supports an optional **20-event preview inside raw export (option 1)**. The existing bounded LOG/PQ engine and results viewer remain implementation helpers.

## Preview workflow

1. Select raw export, choose 1–20 token-visible device UUIDs/accounts, a filter, the fixed time interval, schema mode, page size and destination.
2. Answer Y to preview. The toolkit copies the export plan and changes only the preview limit to 20; account/device scope, expression and start/end remain identical, including a 400-hour export window. It launches a read query only after this explicit choice.
3. Browse the limited sample, inspect scope/errors with D or export the loaded sample with E. A sample is not a full export. Return to the workflow and confirm the full export separately; preview never creates/reserves the full output files or changes its page size.

SDL credentials, permission checks, owned-query cleanup, scope/retention caveats and all wire-contract rules below still apply. The private legacy interactive plan builder limits custom queries to seven days; that does not restrict a preview copied from a valid bulk plan.

Example filters (device UUID restrictions are added automatically):

```text
src.process.cmdline contains "powershell"
event.dns.request contains "example.com"
dst.ip.address = "192.0.2.10"
event.login.userName contains "alice"
```

Example PowerQuery:

```text
event.category = "dns" | group count() by endpoint.name
```

The builder preserves quoted pipe characters and scopes the leading filter with endpoint UUIDs. It rejects unbalanced leading-filter parentheses/quotes and line comments that could hide the appended scope. Custom pipeline syntax is validated by SentinelOne, not by executing it locally.

## Browser query builder

Reusable presets live in the [browser PowerQuery builder](../s1-query/README.md), at `/s1-query/`. Build/copy queries there, then paste PowerQuery summaries into SentinelOne. Raw Events filters can be used in CLI raw export and its preview. The CLI continues to apply selected account IDs/UUIDs, an anchored time range, output limit and final confirmation, and retains JSON/CSV exports. Browser device filters intersect with CLI device filters. Incident queries also constrain `event.time`; choose a CLI/console time window covering the incident because both windows apply.

## API contract and authentication

Implemented against the user-provided **`swagger_2.1.json` Body Schema**, not its potentially inaccurate polymorphic Body Sample:

- **POST `/sdl/v2/api/queries`**: `queryType` LOG/PQ, `queryPriority=LOW`, `tenant=false`, selected `accountIds`, fixed `startTime`/`endTime`, and exactly one of `log` or `pq`.
- LOG uses `filter`, `limit`, `ascending=false`; subsequent pages use the oldest wire-event `cursor` with **`exclusive=true`**. The API always returns each page in ascending timestamp order even for newest-first selection. The client reverses that order for browsing and preserves equal-timestamp cursor ordering instead of guessing it from timestamps. Duplicate cursors are skipped and flagged.
- PQ uses `query`, `resultType=TABLE`, `frequency=LOW`. Plots/facets/distributions and saved-search changes are not exposed.
- **GET `/sdl/v2/api/queries/{id}?lastStepSeen=0`**: polls about once per second using the original **`X-Dataset-Query-Forward-Tag`** header. Response IDs must match the launched query. `data=null` or omitted data is pending; `error` takes precedence. Version 0.3.4 also waits when non-null data accompanies `stepsCompleted < stepsTotal`, rather than treating an apparent placeholder as ready. Non-null data with finished counters is consumed once. Missing counters leave completion uncertain. Polling requests results from step zero: the API describes this parameter as the step to start returning results from, and this client consumes only the final snapshot rather than merging intermediate steps.
- **DELETE `/sdl/v2/api/queries/{id}`**: required cleanup of that session's own launched job with the same routing header. It never targets agents, threats, saved searches or arbitrary IDs. 204 confirms deletion; 404 means the job is already absent. Cleanup failure remains UNKNOWN and prevents further launches from accumulating jobs until disconnect/reconnect/cleanup review. Cancellation attempts cleanup too; disconnect retries known pending cleanup before disposing credentials. An unknown launch outcome cannot be safely deleted without its ID/routing header.

SDL uses **Bearer service-token authentication**, separately from MGMT's ApiToken header. The supplied help specifies **SDL Query API → View**, with Global/Account access; actual licensing and token/account/site permissions are enforced by the console. Agent inventory access is also needed for the picker. Working options 1–5 do not establish SDL query permission. No role, token, license or console configuration is created or modified.

This extends the read-only diagnostics boundary with an owned **query-job lifecycle**: POST allocates a read query and DELETE releases that job. It adds no endpoint remediation, process action, scan, isolation change, ingestion or GraphQL mutation. The deprecated Deep Visibility endpoints are not used.

## Response compatibility

Launch/poll accept a root QueryResult or one `data` envelope containing it. Pending serializers may omit the null data member; polling continues until non-null results without explicitly unfinished progress, error or timeout. HTTP-200 error envelopes do not become successful empty queries. If both root and nested query IDs are present, ownership is ambiguous and the client stops.

Query IDs are opaque and are not decoded. Dots within IDs are permitted, while dot traversal segments, controls, unsupported characters and excessive lengths are rejected. Only the exact returned launch ID may be polled/deleted with its original routing header at the connected origin. A response with no supported ID reports field names/types (not ID values or raw bodies), without guessing aliases such as queryId or retrying the launch. The production missing-ID report does not by itself establish which compatibility difference occurred; live retry is still needed.

## Scope and completeness

LOG device filters and account IDs are explicit. In advanced PQ mode, device UUID restrictions apply to the **initial filter**; joins/unions/subqueries can read other devices within the selected authorized accounts. The preview/report says so. Account IDs remain in the request with `tenant=false`; there is no automatic global/all-device fallback.

Raw LOG results display UTC time, endpoint/UUID, category, source and target process/command line, user, DNS and destination IP when present, preserving all redacted native event fields. API timestamps are nanoseconds; display uses .NET's 100 ns precision and retains the original nanosecond value as text. Missing endpoint names fall back to a clearly labelled UUID/serverHost field rather than pretending a known device name. PQ rows retain column definitions/types and values; they may be aggregations rather than individual events, and timestamp units are not guessed.

Reports preserve the query, fixed range, selected scope, collection UTC timestamps, resolved server range, query progress/CPU/error metadata, row/page counts, estimated matches, partial flags, warnings and cleanup status. Routing headers and server query IDs are not exported. PQ column names are preserved (including `Raw`/`Console`); CSV metadata uses collision-safe `__s1_` names rather than overwriting query output. Secret-like named PQ columns are redacted in both summaries and details.

A full client row cap is conservatively partial because further events may exist. Reported counts may be estimates. Short/empty exhausted pages can complete only the requested query scope; missing data/pagination shapes, invalid/decreasing pending progress, unconfirmed cleanup, server omissions, time-limited results, discarded array items, missing PQ completeness signals and warnings prevent a complete label. None proves the absence of activity: token visibility, ingestion, retention, query/data-source coverage and sequential paging still apply.

## Full raw-query export

For exports exceeding the interactive row/time bounds, use main-menu **1**. It streams raw LOG pages into a JSON array with a completion manifest, supports the 400-hour use case, and offers a bounded preview inside that workflow. See [Bulk raw export](BULK-EXPORT.md). A normal **E → JSON** export contains only the loaded dataset, even if its query matched many more events.

## Bounds and failures

- 120-second collection-loop budget, at most 50 LOG page jobs and the selected output cap. A final in-flight request plus cleanup can extend this budget by up to roughly 20 seconds.
- Each SDL HTTP request has a 10-second cancellation timeout and inherits the 8 MiB response buffer/TLS/redirect restrictions of the session client.
- Polls and continuation jobs are paced about one second apart. The documented query TTL is 30 seconds; long pauses/failed polls may expire the job. Server rate-limit/permission errors stop collection and preserve completed earlier pages.
- Launches are **never automatically retried** after an ambiguous response: a retry could create a second server job. HTTP failures/error envelopes are not silently changed into successful empty searches.
- On normal completion, failure and cancellation, cleanup is attempted only for registered IDs at the original origin. An unconfirmed/unknown job may need server expiry or console review; the tool never claims that an unacknowledged DELETE succeeded.

No tokens are saved in reports or files. Both the MGMT and SDL token literals are redacted from responses/reports; sensitive event text and user-supplied query strings still require appropriate handling. JSON is the full diagnostic export; CSV contains summary/table rows. Existing output files are not overwritten.

## Maintenance and validation

`modules/Events.ps1` contains the separate SDL request boundary, plan builder, ownership ledger, polling/paging and result mapping. `modules/EventMenu.ps1` adds the device picker, query/time prompts and shared results browser. `tests/Sync-S1.ps1` embeds both into the hash-verified release.

`tests/Test-S1Events.ps1` uses synthetic responses matching the supplied Swagger models: LaunchQueryRequestBody, QueryResult, LogAttributes/LogEvent/LogResultData and PQAttributes/TableResultData/Column. It tests auth/headers/owned cleanup, progress, fixed scope, quoting, chronology/cursors, empty/partial/error results, limits, cancellation, credential cleanup and exports. The supplied 14 MB Swagger file and help archives are reference data, not executed or committed. No live token/console was available; actual query permissions, retention, tenant field availability and data-volume behavior still need live validation.

Version 0.3.5 shares LOG page-order detection with the bulk exporter. Exact nanosecond timestamps establish ascending or descending wire order; only ascending pages are reversed for newest-first browsing. Both directions continue from the oldest event. Equal-only pages inherit the observed direction (initially the documented ascending convention); mixed or missing timestamps stop rather than guessing.
