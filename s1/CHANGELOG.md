# SentinelOne Toolkit changes

## 0.5.1

- Base the finished zero-events warning on cumulative committed collection events rather than the current part. An empty resume that establishes cursor exhaustion can complete a nonempty verified collection.
- Add a regression that cancels after three saved events and resumes with an empty final page, expecting Events=0, CollectionEvents=3 and Complete=true when all other checks pass. Preserve genuine zero-collection and integrity/coverage warnings.

## 0.5.0

- Add manifest-driven resume into a fresh numbered JSON part, preserving original data/manifests. Reconstruct the original console/query/time/device/account/schema/page-size plan and use a new owned API query with the committed event cursor, never a saved query-job ID.
- Save schema-2 checksummed data/checkpoints, collection identity and per-part/cumulative counts. Validate the full collection, plan fingerprints, immutable manifest/data hashes, strict streamed JSON/count/order/tail evidence and destination collisions before submission; recheck source hashes before/after collection.
- Support schema-1 imports only with explicit missing-baseline acceptance and persistent integrity uncertainty. Refuse missing/changed/unclosed files, changed plans/consoles, exhausted collections, invalid chains and cursor overlap. API cursor rejection retains a partial new part without automatic fallback.
- Keep tokens memory-only and require an independently entered console if disconnected, plus separate final resume confirmation. Include resume tests in Linux/Windows PowerShell 7 CI; document backend cursor/retention, integrity and hosting limits.

## 0.4.0

- Replace console-style status/browsing entries with three export workflows: raw EDR JSON, endpoint inventory JSON/CSV and active-threat snapshot JSON/CSV. Preserve connection/token controls and internal device discovery; label the MGMT record limit separately from uncapped EDR collection.
- Fold Event Search browsing into an optional 20-event raw-export preview using an unchanged copy of the exact selected scope/filter/time range. Full export still requires independent confirmation and no destination files are reserved by preview.
- Refresh inventory/threat snapshots before direct export and preserve native records, active-only filtering, coverage/error metadata, caps, formula-safe CSV and no-overwrite behavior. Retain low-level diagnostic/query helpers for compatibility; no resume/time-splitting/queue features added.
- Update the site card, documentation and synthetic menu-routing, snapshot-export, preview-isolation and confirmation tests.

## 0.3.10

- Finalize engine pipeline stops as CANCELLED even when PowerShell bypasses the cancellation catch. Record an explicit interrupted event count and make a best-effort direct-host summary when normal pipeline output is discarded.
- Checkpoint complete flushed pages with their file length and count. On cancellation/error, discard an uncommitted separator/page prefix, close the JSON array and retain the committed count. Never mark interrupted output complete or cursor-exhausted.
- Add actual PowerShell engine-stop and mid-stream partial-write cancellation tests in addition to the prior synthetic exception test. Abrupt process termination/power loss still cannot guarantee finalization.

## 0.3.9

- Reuse the already-redacted final page from the live HTTP reader instead of traversing every native record again in bulk export. Compute a boolean marker in the client response envelope only after successful JSON parsing/filtering, and propagate it only from the accepted final response.
- Keep defensive filtering for custom/unmarked providers, non-boolean markers and API payload flags. Preserve metadata/error redaction, both credential literals, named secret fields, nesting limits and all range/cursor/cleanup checks.
- Add malformed-response, forged payload marker, pending/final provenance and export traversal/redaction regressions. Live speedup remains to be measured with the existing phase timings.

## 0.3.8

- Raise bulk page size to a default of 1,000 (API-documented default) with a client maximum of 5,000; remove the shared body's 500 clamp only for raw bulk plans. Keep interactive pages capped at 500, the 8 MiB response limit and manual smaller-page selection.
- Add elapsed request/download and decode/redaction timings at the SDL boundary, plus poll-wait/cleanup timings per page. Aggregate query/read, local-processing, pacing and throughput evidence in the export manifest; show per-page phases and events/s during export.
- Preserve sequential cursor/range checks, one-second pacing, cleanup, streaming and 429/error stop behavior. No unbounded pages, parallel query jobs or automatic retries introduced.
- Add request-limit isolation, 1,000-event response, timing aggregation and timing privacy regressions. Live throughput still needs a retry; larger responses may require a smaller page size for verbose records.

## 0.3.7

- Redact management and SDL credentials in one tree traversal per security boundary instead of walking the page separately for each credential. Keep both redaction boundaries, named-secret filtering, depth limits and call-local credential cleanup.
- Serialize each bounded page once, then append its elements to the output JSON array, rather than invoking ConvertTo-Json for each record. Flush and update counts/manifests after completed page writes.
- Default bulk exports to 500 records per page (still configurable 1–500); retain request/poll pacing, response limits, sequential cursor/range checks, cleanup and partial-file handling.
- Add dual-credential nested-key/array/scalar redaction and JSON delimiter/Unicode/single-event round-trip regressions. Local synthetic timing excludes server execution/network and does not guarantee live export speed.

## 0.3.6

- Accept resolved upper time bounds that exactly follow the previous oldest cursor timestamp (or +1 ns) during newest-first bulk paging, while keeping all request time ranges anchored. The supplied live manifest demonstrates that boundary convention after 5,500 events.
- Keep exact first-page/start checks and reject unexplained gaps, changed starts, expansions or events outside the original range/forward of the continuation boundary. Invalid range evidence now sets RangeVerified=false instead of retaining a misleading true flag.
- Record bounded first/last page range validation and a cursor-bound page count; retain raw server resolved range and existing approximate-count warnings. No row cap, silent range changes or resume behavior added.
- Add synthetic 6,000-event/13-page cursor-bound tests, fixed request-range assertions and rejected-gap/start/expansion/forward-event cases. Live end-to-end cursor exhaustion remains to be verified.

## 0.3.5

- Inspect LOG page timestamp order instead of always reversing according to the schema. Preserve descending wire pages, reverse ascending pages and continue from the oldest event in both the raw exporter and interactive Event Search.
- Preserve wrapped numeric/boolean scalars during redaction instead of treating them as objects; protect exact timestamp values.
- Compare exact integer nanosecond timestamps, carry observed direction into equal-time pages, and stop on missing/malformed/mixed timestamps rather than guessing. The first equal-only page retains the documented ascending tie convention.
- Add bounded first/last page ordering evidence to bulk manifests. Validate all page cursors before streaming that page; genuine overlap, cycles and uncertain results still stop with partial output.
- Add ascending/descending, one-nanosecond precision, 401-event multi-page export, equal-time continuation and invalid-order regressions. Live wire order is not established by the screenshot alone and requires retry evidence.

## 0.3.4

- Supersede 0.3.3's non-null-data-only readiness check: data with explicitly unfinished progress counters keeps polling the same owned query until progress finishes, errors or the existing budget expires. Do not fail immediately or certify an empty placeholder as final.
- Poll with lastStepSeen=0 to request results from the start on each poll, because the page reader consumes only the final snapshot. Earlier result-bearing steps must not be skipped by an advancing watermark. No cross-response merging or duplicate streaming.
- Preserve bounded first/last page diagnostics (initial/latest counters, data presence, match count, poll count and readiness) in bulk manifests without IDs, routing tags or event content. Missing progress evidence and zero-row exports remain explicitly uncertain.
- Add synthetic pending-empty/nonempty, final cumulative snapshot, timeout/cleanup, missing-progress and zero-result regressions. The live zero-result cause is not established by the previous manifest; token visibility/account/retention still need live comparison.

## 0.3.3

- Follow the documented Launch/Poll completion contract: non-null data is a ready page even if progress counters lag. Null or omitted data remains pending regardless of counter equality; query errors still take precedence.
- Keep full-export completion checks separate: explicit cursor exhaustion, resolved range, count uncertainty, output flush and owned-query cleanup remain required. No result-scope widening or request retries added.
- Add synthetic launch/poll readiness regressions and an integrated page-reader-to-JSON-export test with lagging counters, cursor continuation and cleanup. Live console validation still requires retry.

## 0.3.2

- Accept the documented root QueryResult or a single data-wrapped QueryResult on launch and poll. Treat omitted/null pending data as pending, never successful empty output.
- Accept opaque dotted query IDs while rejecting traversal segments/control characters and requiring the exact owned launch ID on polls. No ID decoding, guessing or arbitrary cleanup.
- Diagnose unsupported responses with bounded field names/types and ID length, never ID values; reject ambiguous/error envelopes. Preserve schema/error handling and export limits.
- Add synthetic wrapped-response, pending-null omission, dotted-ID, mismatch, traversal, error-envelope and safe-shape regression tests. Production response shape still requires live retry validation.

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
