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

Seven **troubleshooting and investigation** templates:

| Template | Parameters and behavior |
| --- | --- |
| Process storyline activity | Required exact Storyline ID; searches source, target and source-parent storyline fields, retaining available related telemetry. |
| DNS request failures | Explicit DNS Unresolved events; optional domain/process substrings. Missing response codes are not guessed to be failures. |
| Connection failures / non-success statuses | Optional destination IP, TCP port (1–65,535), process and exact failure status from your console. Without an exact status, selects present values other than documented SUCCESS and warns that unknown/pending values may match. |
| Remote logins | Optional exact user and source IP; RDP/cached remote interactive by default, optionally network logon types. Uses `src.endpoint.ip.address` for login origin and retains success/unknown/failure outcomes. Network authentication is not proof of an interactive session. |
| Service creation / remote administration commands | Optional exact process user. Matches sc.exe create, PowerShell New-Service and PsExec/PAExec launches as candidates, not proof of installation or success. |
| Security/logging tampering command candidates | Optional process/user; logging clears/disables, audit disabling, Defender-preference commands and stop/configuration commands mentioning named security/logging services. No argument evaluation, decoding or verdict; legitimate configuration also matches. |
| Downloaded files followed by execution | Required file/path fragment and 1–1,440 maximum minutes after download (default 15); PowerQuery-only correlation, described below. |

Optional fields may be left blank to omit their restriction. Provided values use the same validated/quoted parameter handling as other templates. The new grouped summaries include agent UUID as well as endpoint name so same-named endpoints are not silently combined.

Ten **infected-machine investigation** templates bring the library to **34 templates**:

| Template | Parameters / interpretation |
| --- | --- |
| IIS lineage and activity by process UID | Storyline ID and optional worker UID. Unlike the basic storyline summary, groups source/parent/target UIDs with event type so recorded relationships remain inspectable. Only Process Creation is a creator/child edge; no recursive/complete tree is inferred. |
| Files written by process/storyline | Select Process UID or Storyline ID and its recorded value; optional path. Attributes File Creation/Modification to the **source** identity, not to whichever process appears as target. |
| Connections and DNS by storyline | Source storyline ID; group domains, destination IPs/ports, process UIDs and reported status. Requests are not proof of transfer or C2. |
| Web-root file changes | Required absolute root directory, optional single extension. Anchored literal directory boundary applies to current/old rename paths; extension and root must match the same path. Windows paths use case-insensitive matching, POSIX paths case-sensitive matching. Deployments also match. |
| Module loads / unusual-path candidates | Source process UID/storyline; optional module path and common user/temp-directory view. Uses documented module.path/sha1/md5 fields; path heuristics do not inspect ACLs or establish signature/injection status. |
| Persistence activity candidates | Optional exact user/storyline and path fragment. Task events, service/Run-prefixed registry activity and selected creation commands; not complete persistence coverage or proof a change succeeded. |
| Credential-access candidates | Optional process/user. Recorded LSASS cross-process operations, selected dump/hive-save/tool/filename candidates; exposes accessRights without guessing its bitmask meaning. Handle access is not credential theft and legitimate security tooling can match. |
| Lateral-movement candidates | Optional source device name, user and destination IP. Uses correct source/user fields for each event branch. Destination IP deliberately narrows to outgoing connection candidates; login/tool destination fields are not invented. |
| Payload prevalence across agent identities | Hash, exact filename, path fragment or command text. Summary groups by agent UUID, retains newest endpoint name and min/max event.time, then counts those groups with overall_count(). Reinstalls/renames and account/device/time/retention/server limits constrain interpretation. |
| Recorded activity after containment | Required device UUID/name and UTC timestamp. Filters event.time from that instant; does not assert containment happened or failed, and local activity can continue under network isolation. Delayed ingestion and clock errors require review. |

Use device UUID filters for focused UID/storyline pivots. For prevalence, widen the device/account scope deliberately: existing filters are retained, never silently removed. Prevalence counts **agent identities**, not guaranteed physical machines; counts are computed from grouped query rows before the displayed row limit, subject to server omissions/caps. Unknown/missing UUIDs are excluded from that count.

For post-containment searches, set the console time range to cover containment through now. The supplied timestamp is an event-time pivot, not an ingestion timestamp or an API-verified isolation/remediation record. Future timestamps are rejected; delayed arrival of older events does not itself establish new execution after containment. Global device filters intersect with the required device.

### Download/execution correlation

This template uses a documented **sql inner join**, retaining all matching pairs. The download input is a File Creation event with an HTTP(S) `tgt.file.origin.locationPath`; the execution input is a Process Creation event. Both require nonempty agent UUID/path and recorded event time, join on **agent UUID and exact recorded path**, then require `executedAt > downloadedAt` and a gap no greater than the chosen minutes (EDR epoch milliseconds). Output preserves both event IDs, times, path, origin URL, downloader, executable and command line. Equal millisecond timestamps are excluded because they do not establish later execution.

It yields **candidate pairs**, not proof of the same file contents or malicious execution. Multiple downloads/launches can multiply rows. Renames, differing path case, temporary download names, absent origin fields and interpreter-launched scripts can be missed. Use a specific file/path, device UUIDs and a narrow console time range; joins can be expensive. The optional Events-filter view is disabled for this template because an individual-event filter cannot express the relationship; preview text describes pairs rather than event counts.

Device filters chosen on this page are inserted into **both join inputs**. An initial filter added by CLI option 6 does not automatically constrain independent subqueries. When pasting the correlation into the CLI, set device UUIDs here too and choose matching CLI devices/accounts/time. Console/account permissions and retention still apply. The page never runs the query.

**PowerQuery summary** is the default output for ordinary templates; the download/execution template uses **PowerQuery correlation**. It groups matching telemetry, counts events, records min/max `event.time` and sorts descending by count. First/last values retain native units; supplied EDR examples use epoch milliseconds. **Events filter** produces just the underlying S1QL 2.0 filter for individual records.

Optional endpoint-name or agent-UUID filters accept 1–20 devices, one per line. Names may be duplicated across accounts; UUIDs are preferable. These filters are not an access boundary. Choose the correct accounts/devices, **time range and result limits in SentinelOne**. This tool does not launch queries or determine completeness.

The incident template adds an epoch-millisecond `event.time` interval to the query and shows its UTC bounds. Set the console/CLI time picker to cover that interval: the picker and query constraints both apply. Future-ending intervals are rejected rather than silently shortened.

## Interpretation and safety

Each preset shows its purpose, telemetry fields, limitations and the supplied Operations Center help reference. The library uses documented S1QL 2.0 and PowerQuery group/sort syntax with concrete process, DNS, login, network, file and scheduled-task field examples. Server dialect and field availability still require live console validation.

Process Creation uses `src.process` for the creator and `tgt.process` for the newly launched process. IIS matches direct creations attributed to w3wp.exe. Failed logins require an explicit false success flag. Outbound connections are recorded attempts, not proof of transfer. Service/task candidates combine task events, service registry paths and sc.exe/schtasks.exe executions; they are not a complete service audit and may include read-only commands. Common temporary-folder matches are not exhaustive.

DNS matching does not search arbitrary URLs. IP matching uses exact recorded source/destination strings, not a network scan; equivalent IPv6 representations may differ. User identities (bare name, DOMAIN\\user, UPN) are not assumed equivalent. Command-line text is not decoded; file/path searches do not scan arbitrary command-line arguments. Missing telemetry depends on OS, agent, policy, permissions, retention and ingestion. No matches does not prove absence, and a match is not a malicious verdict.

Parameter values are validated and quoted with JSON-compatible string escaping, never evaluated as query syntax or JavaScript. Single-pass replacement prevents placeholder text inside a value becoming another parameter. Operators, grouping fields and directions come only from the reviewed catalog. Hashes/IPs/time windows have type checks; blank required/control-containing/excessive inputs disable copying; blank optional fields are omitted. All user-derived display uses DOM text/value properties. Only the reviewed download/execution template generates a read-only join. Web-root regexes escape user text and enforce a directory boundary; users do not supply regex syntax. The prevalence summary groups by UUID before counting to avoid counting endpoint renames as separate agents. No unions, lookup writes or saved-search actions are generated.

## Maintenance and validation

`catalog.mjs` is the canonical data source for all 34 presets; `engine.mjs` builds query strings and `app.mjs` renders controls. This is a standalone static page using the existing dark Workbench styles, with no build-time dependencies.

Run `node --test tests/Test-S1QueryBuilder.mjs`. It covers every preset, both views, string escaping/injection, typed parameters, device filters, optional parameters, remote-login semantics, port/status validation, incident bounds and both-input scoping/strict ordering for download correlation. `tests/Test-S1QueryBuilderUI.cjs` exercises live preview, copy/fallback, invalid-input clearing, DOM safety, reset, no remote/API requests and desktop/mobile layout using Playwright and a local static server. CLI API tests remain separate and synthetic. No live SentinelOne token or customer console was used.
