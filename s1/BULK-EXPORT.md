# Streaming raw-event JSON export

Use main-menu **1 — Export raw EDR events to JSON** for the raw event query across a fixed interval. Its optional preview loads at most 20 events; preview E → JSON exports only that sample.

## Example: one agent, 400 hours

For `agent.uuid = "fa80aac6bf4d42919cd42f5e861f6937"`:

1. Connect to the console and select option 1.
2. Select the inventory device with that exact UUID and press D. The plan includes its reported account ID; there is no name-only/global fallback. Inventory permissions/caps still determine which agents can be selected.
3. Leave the additional filter blank to export all events for that selected UUID. Alternatively paste the same raw filter; it intersects with the selected UUID/account scope. PowerQuery/grouping pipelines are rejected because this mode exports individual raw events.
4. Accept **400 hours**, or choose C and explicit UTC start/end timestamps. The end is fixed once, not moved between pages. To reproduce an older console view exactly, copy its absolute time bounds and convert them to UTC; a new relative 400-hour interval will have different endpoints.
5. Choose **All Data** (default), or optional **EDR field validation**. The API's `scheme=edr` validates field names; it does not select a product/data source. No `i.scheme` predicate is injected: seeing that property in returned records does not establish that it is accepted by the EDR search schema. Product/license/role/retention visibility still applies; this switch does not promise equivalence to the console's product selector. Use All Data when reproducing your raw agent UUID query without extra schema restrictions.
6. Choose records per API page, default 1,000 (1–5,000). Smaller pages can help when verbose events exceed the existing 8 MiB response limit.
7. Enter a full `.json` filename or accept a timestamped unique name in the existing local `Random-Toolkits/s1/reports` directory. Reuse an appropriate service-user token or enter a separate masked SDL token, using main-menu S or the workflow prompt.
8. Review the exact query, selected accounts/UUIDs, anchored times, schema/filter mode and file path, then explicitly confirm. No query job or output files are created before confirmation (inventory connection/selection can perform existing read-only API calls).

Optionally preview up to 20 events before the final export confirmation. Preview uses the same fixed scope/filter/time interval and a copied plan with a smaller row limit; the full export page size and filenames remain unchanged. No full-export files are created before its final confirmation.

## Files and completeness

- **`<name>.json`**: a standard JSON array of native API LogEvent records, including timestamp, cursor, values and serverInfo. Raw native fields are preserved subject to the existing credential/secret-field redaction and nesting-depth limits. This is not a byte-for-byte forensic image. Nanosecond timestamp integers can exceed JavaScript's safe-number range; use an integer-preserving parser when exact numeric timestamps matter.
- **`<name>.json.manifest.json`**: query/scope/version, collection UTC timestamps, event/page counts, first estimated count, state, cursor exhaustion, requested/resolved-range evidence, JSON closing status, errors/warnings and coverage notes. Credentials, query-job IDs and routing headers are never exported.

The exporter does not accumulate the event dataset in memory. It retains a page, the previous page's cursor set and hashes of page-boundary cursors to detect repeats/cycles. The exporter detects ascending/descending wire order and continues from the oldest exclusive cursor, using the tie convention described below. It continues even after a short page; **only a subsequent empty page establishes cursor exhaustion**.

`Complete=true` requires successful cursor exhaustion, output close/flush, matching resolved time-range evidence, and no count/range uncertainty. Missing range evidence, count discrepancies, malformed pages/cursors, repeated cursors, cleanup failures or API errors cannot become a complete empty result. First-page bounds must match the request. Continuation pages may use the precisely validated cursor upper bound described below; unexplained range changes stop collection. Estimated counts are not exact totals.

Version 0.3.4 supersedes the non-null-data-only readiness check in 0.3.3. Non-null data with explicitly unfinished progress counters keeps polling the same query; no intermediate snapshot is streamed or interpreted as cursor exhaustion. Polls use `lastStepSeen=0` to request results from the start, because only the final snapshot is consumed. Errors/timeouts retain earlier completed pages. Missing progress evidence adds uncertainty. The supplied API docs describe non-null data as completed, but the client now conservatively waits when progress contradicts that signal; deployments whose counters never finish will time out rather than falsely certify results.

The manifest retains bounded `FirstPageDiagnostics` and `LastPageDiagnostics`: initial/latest numeric counters, data presence, match count, poll count and readiness. No query IDs, routing tags, cursors or event content are included in these diagnostics. A finished zero-row export receives a visibility/range/account/retention warning and `Complete=false`, even if the API estimated zero. It does not establish that the device had no activity. Relaunch and choose a new output filename after an earlier attempt.

Even Complete refers only to the API cursor's **token-visible retained telemetry in the selected scope and interval**. It is not an atomic snapshot, proof of all historical logs or proof that absent activity did not occur. Late ingestion, retention changes and backend behavior can affect sequential pages. No live console export was available during implementation.

## Bounds, errors and cancellation

There is no interactive 10,000-row or 50-page cutoff. Default overall runtime is 24 hours (the callable function supports 1–168 hours), with a 120-second per-page poll budget, 10-second HTTP cancellation timeout, 8 MiB buffered response limit and approximately one-second pacing between pages. In-flight requests/cleanup can extend the overall limit. Client lookback is bounded to 365 days; that does not expand server retention or guarantee that the server permits that interval.

Existing SDL launch/poll/owned DELETE cleanup and Bearer service-token handling are reused. An ambiguous launch is not automatically retried. Rate limits/permissions/expired jobs/disk errors stop export and retain partial files. There is no automatic resume or append-to-existing-file behavior. Use main-menu Resume with the latest manifest to continue into a new part, or choose a new filename to start again. See [resume](RESUME.md). The manifest is updated after each completed page.

Ctrl+C attempts to close/flush the JSON array, update the manifest as cancelled and clean up the owned job. Real PowerShell interruption, disk errors, process termination or power loss can prevent finalisation: an IN_PROGRESS manifest, missing/invalid manifest, or malformed JSON is **not** a successful export. Data I/O failures may leave an invalid last record even if a later close can be written. Review the manifest and preserve partial files. Server TTL/console review may be needed for unconfirmed job cleanup.

Files use CreateNew, never overwrite, and receive owner-only read/write mode on Unix; Windows uses inherited destination ACLs. Default Unix report directories use owner-only access. Exports can contain sensitive command lines, usernames, paths and other embedded data that generic secret-field redaction cannot fully identify. Tokens remain in memory; no credentials are saved for resumption.

## Validation

`tests/Test-S1BulkExport.ps1` uses synthetic pages and verifies 400-hour planning, All Data/EDR-validation semantics, native fields/redaction, short-page continuation, over 10,000 events / 50 pages, exclusive oldest cursors, existing-file protection, API failures, duplicate cursors, range/count uncertainty, cancellation, Unix modes and declined confirmation. It runs alongside the existing S1 tests on Linux and Windows PowerShell 7.4+; no customer API requests are made.

### HTTP 400 diagnostics

HTTP 400 means the server rejected the request/query, not that zero events matched. The toolkit displays bounded, sanitised code/message/validation details from structured error responses and includes them in partial-export errors. It never dumps full error bodies, request headers/input objects, non-JSON HTML or credentials. HTTP 401/403/429 are labelled separately. There is no automatic retry with filters removed or a broader schema mode. For v0.3.0 EDR-mode failures, retry All Data with a new filename; prior files are retained and never overwritten.

### Launch response compatibility

Version 0.3.2 accepts root or single-data-wrapped query results, permits safe dotted opaque IDs, and polls pending results even when a null data member is omitted. Unsupported shapes show field names/types rather than raw values; ambiguous/error envelopes stop without ID guessing or launch retry. Relaunch the toolkit and use a new filename after an earlier partial attempt. A query may still require server TTL expiry when ownership could not be established.

## Page order compatibility (0.3.5)

The supplied schema describes ascending wire order regardless of the requested direction. The client now inspects exact integer nanosecond timestamps instead: ascending pages are reversed, descending pages are retained, and continuation uses the oldest event. Equal-only pages use the last observed direction, with the documented ascending convention as the initial fallback. Completely tied timestamps on the first page remain a compatibility limitation; repeated cursors still stop rather than guessing a different direction.

`FirstPageOrdering` and `LastPageOrdering` record wire/tie order, event count and oldest/newest timestamps without event content or cursors. Mixed order or invalid/missing timestamps stop with partial output. The entire page's cursor set is checked before any records from it are streamed; overlap/cycle checks are preserved. This addresses a possible ordering cause of the 200-row/overlapping-page failure; the live screenshot did not itself establish wire direction.

## Cursor-resolved ranges (0.3.6)

Newest-first cursor queries may report an effective `resolvedTimeRange.end` equal to the previous page's oldest event timestamp, or that timestamp plus one nanosecond for a half-open boundary. The observed live manifest used the +1 ns form. This describes the continuation page, rather than a change to the requested export interval. The client accepts only that exact cursor-related upper bound (inside the requested range), with an unchanged original start. The first page must still resolve to the original bounds. All outgoing page requests retain the original start/end.

Unexplained shortening, start changes, expansion, out-of-range events or events newer than the prior oldest boundary stop with partial output and invalid range evidence. Missing evidence remains uncertain. `FirstPageRange`/`LastPageRange` record the validation mode and numeric resolved/previous-oldest timestamps; `CursorRangePages` counts accepted cursor-bound responses. `ResolvedTimeRange` remains the latest server-reported page range. `RangeVerified` covers the checked sequence, not equality of every page's effective range to the initial request.

Estimated matches are approximate and are not an export row cap; a discrepancy remains a warning even after collection reaches cursor exhaustion. No append/resume is provided: use a new filename when retrying a partial export.

## Export processing (0.3.7)

Version 0.3.7 used a default of 500; 0.3.8 raises the bulk default as described below. Both credential literals are applied in a single redaction traversal at each existing security boundary; native secret-field filtering and the depth limit remain. A bounded page is serialized once and its array elements appended to the output array. Output is flushed and counts/manifest updated per completed page. The dataset is still streamed rather than accumulated in memory; temporary JSON text is limited to one page.

The one-second query polling and page pacing remain, as do the response limit, error/429 stop behavior and all cursor/range/cleanup checks. Smaller page sizes remain available for verbose events. Client processing is reduced, but live throughput also depends on SentinelOne query execution, event size, network and local disk performance.

## Larger pages and timings (0.3.8)

Bulk exports default to 1,000 events per request (the supplied API specification's default) and allow 1–5,000. The specification describes a typical per-request maximum of 5,000; backend limits may differ. The client no longer clamps raw bulk requests to 500. Interactive searches retain their 500-event pages. Cursor continuation still runs after short pages and stops only at an explicit empty page.

Try the default 1,000 first; 2,000 or 5,000 may reduce query launches for compact events. The 8 MiB response limit remains: verbose responses can fail, in which case retain the partial files and retry with a new filename and smaller page size. No automatic replay, dynamic scope changes or unbounded buffering are added.

Progress shows average events/s and per-page request/download, decode/redaction, poll-wait and local-processing seconds. `Performance` in the manifest records cumulative `QueryReadSeconds` (the complete page-reader call, including cleanup), `HttpSeconds` and `DecodeRedactSeconds` for launch/poll responses, `PollWaitSeconds`, `CleanupSeconds`, `LocalSeconds`, `PacingSeconds`, elapsed time and events/s. Query/read includes its subcategories, so these fields are not additive. Cleanup includes its own request/processing. Local time includes fallback redaction when required, range/order/cursor validation, serialization and writing; manifest checkpoints/final flush and miscellaneous overhead are reflected in elapsed time. Transport failures/cancellation may leave partially observed timing; `TimedResponses` indicates coverage. Timings contain no headers, job IDs, tokens, queries or event payloads.

This targets the observed roughly nine seconds per 500-record page by reducing query count and making the remaining bottleneck visible. It does not establish a live speed multiplier; SentinelOne execution time, event size, network, CPU and disk still apply. The existing one-second polling/page pacing and all integrity checks remain.

## Avoid duplicate record filtering (0.3.9)

The live SDL HTTP boundary already applies both token literals, named-secret filtering and the depth limit before returning parsed data. It now sets `RedactedByClient` in its own response envelope only after successful filtering. The page reader propagates that boolean only from the accepted final response; API root/data fields with that name are ignored. Bulk export reuses those records rather than walking them again. Custom/unmarked page providers and non-boolean markers still receive the defensive export-side pass. The marker is an internal client-module contract, not an API-supplied setting or a user option; code running locally can already replace the toolkit's functions and is not an untrusted execution boundary.

Manifest/error filtering, output serialization, request/response limits, scope, range/cursor validation and owned cleanup remain. This targets the observed 2–3 seconds of local processing per 1,000 records. Decode/redaction at the HTTP boundary and server/network time remain, so the existing timings must establish the actual live improvement.

## Interrupted exports (0.3.10)

PowerShell engine cancellation may bypass catch blocks while still executing finally. If export unwinds while IN_PROGRESS, finalization now marks it CANCELLED, keeps Complete=false and records `Interrupted after N events; partial output retained.` A direct host message reports the count and output/manifest paths where the host permits output; normal pipeline summaries are discarded during Ctrl+C.

A checkpoint pairs each complete page's flushed byte length with its event count. Interrupted/failed finalization first discards any uncommitted separator or page fragment, then closes and flushes the JSON array. This can discard an in-flight page, preserving the last completed page rather than certifying an incomplete one. Existing files are still never overwritten and there is no automatic resume. JsonClosed reports successful closure/flush; output and metadata retain cancellation/partial status.

Tests exercise an actual PowerShell pipeline Stop and a real partial stream write, not just a manually thrown exception. This covers cooperative engine cancellation. A host that terminates the whole process on SIGINT, forced termination, lost storage or power loss can still leave unfinished JSON/IN_PROGRESS metadata; no finally block can guarantee recovery when it never runs. Treat such files as incomplete.

## Resume checkpoints (0.5.0)

New exports write schema-2 manifests with a query/scope fingerprint, collection identity, part number, committed event cursor/timestamp, per-file byte count/SHA-256 and cumulative event count. Checksums are calculated after closing the part; source parts are never rewritten. Each new part's manifest lists the collection's parts. The event cursor is intentionally persisted for continuation; service tokens, routing tags and server query-job IDs are not.

Use main-menu option 2 and select the latest manifest. File integrity/strict streamed JSON validation precedes new API requests. A resumed part uses the fixed original query/time/account/device/schema/page-size plan and a fresh owned query job, with exclusive event-cursor pagination. API rejection stops without scope changes, timestamp fallback or automatic replay. Details and legacy requirements are in [RESUME.md](RESUME.md).
