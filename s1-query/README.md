# SentinelOne PowerQuery builder

Browser Workbench → **SentinelOne queries**, or **https://tools.d0xd.com/s1-query/**.

Choose a category and preset, enter any required parameters, then copy the live query preview into SentinelOne Event Search. Everything runs locally: no tokens, login, API calls, uploads or saved parameters. The page uses a CSP with `connect-src 'none'`. Only an explicit Copy action writes the system clipboard; if unavailable, the query is selected for manual copying.

The `/s1` CLI retains **option 6 — Event Search across devices**, raw details and JSON/CSV exports. Its duplicate query-library menu is removed. You can paste browser-built summaries into CLI PowerQuery TABLE mode, or Events filters into LOG mode. CLI account/device filters intersect with browser filters rather than replacing them.

## Templates

Eight **everyday summaries**, requiring no extra query parameters:

- Event count by device and category.
- Most frequent DNS requests.
- Outbound connections by process and destination.
- Explicit failed logins by user and device.
- PowerShell and script interpreter executions.
- Executions from common temporary/download folders.
- Service and scheduled-task activity candidates.
- IIS worker process child executions.

Nine **investigation templates**:

| Template | Parameters |
| --- | --- |
| Domain / DNS | Domain and Exact/Contains matching |
| IP address | IPv4/IPv6 and Source/Destination/Both |
| File hash | MD5/SHA-1/SHA-256 (algorithm detected by validated length) |
| Process | Name or image-path fragment |
| Command line | Literal text |
| User activity | Exact recorded identity |
| File/path activity | Filename/path fragment |
| Parent → child | Exact creator/child executable names |
| Incident timeline | UTC instant and 1–1,440 minutes on each side |

**PowerQuery summary** is the default output. It groups matching telemetry, counts events, records min/max `event.time` and sorts descending by count. First/last values retain native units; supplied EDR examples use epoch milliseconds. **Events filter** produces just the underlying S1QL 2.0 filter for individual records.

Optional endpoint-name or agent-UUID filters accept 1–20 devices, one per line. Names may be duplicated across accounts; UUIDs are preferable. These filters are not an access boundary. Choose the correct accounts/devices, **time range and result limits in SentinelOne**. This tool does not launch queries or determine completeness.

The incident template adds an epoch-millisecond `event.time` interval to the query and shows its UTC bounds. Set the console/CLI time picker to cover that interval: the picker and query constraints both apply. Future-ending intervals are rejected rather than silently shortened.

## Interpretation and safety

Each preset shows its purpose, telemetry fields, limitations and the supplied Operations Center help reference. The library uses documented S1QL 2.0 and PowerQuery group/sort syntax with concrete process, DNS, login, network, file and scheduled-task field examples. Server dialect and field availability still require live console validation.

Process Creation uses `src.process` for the creator and `tgt.process` for the newly launched process. IIS matches direct creations attributed to w3wp.exe. Failed logins require an explicit false success flag. Outbound connections are recorded attempts, not proof of transfer. Service/task candidates combine task events, service registry paths and sc.exe/schtasks.exe executions; they are not a complete service audit and may include read-only commands. Common temporary-folder matches are not exhaustive.

DNS matching does not search arbitrary URLs. IP matching uses exact recorded source/destination strings, not a network scan; equivalent IPv6 representations may differ. User identities (bare name, DOMAIN\\user, UPN) are not assumed equivalent. Command-line text is not decoded; file/path searches do not scan arbitrary command-line arguments. Missing telemetry depends on OS, agent, policy, permissions, retention and ingestion. No matches does not prove absence, and a match is not a malicious verdict.

Parameter values are validated and quoted with JSON-compatible string escaping, never evaluated as query syntax or JavaScript. Single-pass replacement prevents placeholder text inside a value becoming another parameter. Operators, grouping fields and directions come only from the reviewed catalog. Hashes/IPs/time windows have type checks; blank/control-containing/excessive inputs disable copying. All user-derived display uses DOM text/value properties. No joins, unions, lookup writes or saved-search actions are generated.

## Maintenance and validation

`catalog.mjs` is the canonical data source for all 17 presets; `engine.mjs` builds query strings and `app.mjs` renders controls. This is a standalone static page using the existing dark Workbench styles, with no build-time dependencies.

Run `node --test tests/Test-S1QueryBuilder.mjs`. It covers every preset, both views, string escaping/injection, typed parameters, device filters and incident bounds. `tests/Test-S1QueryBuilderUI.cjs` exercises live preview, copy/fallback, invalid-input clearing, DOM safety, reset, no remote/API requests and desktop/mobile layout using Playwright and a local static server. CLI API tests remain separate and synthetic. No live SentinelOne token or customer console was used.
