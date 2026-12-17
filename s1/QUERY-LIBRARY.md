# SentinelOne query library

Main-menu **7 — Query library** uses the same category → snippet pattern as Windows SQL Server snippets. It previews and copies queries offline; its optional **Run** action uses `/s1` Event Search rather than a second API implementation. This is a fixed, reviewed library, not the console's saved-search API: it creates no saved searches and does not persist entered parameters.

## Controls and execution

- Arrow/search menus select a category and query. Investigation templates prompt for their required values; Enter retains a current/default value, B/Q cancels parameter editing.
- **C** copies the displayed unscoped expression with `Set-Clipboard`. Clipboard availability depends on the platform. Choose the accounts, endpoints and time range yourself when pasting into the console. No credential/connection is needed to browse or copy.
- **P** edits parameters. **V** switches **Events (LOG)** and **Summary (PowerQuery TABLE)**. Everyday queries default to Summary; investigations default to Events. Summaries group the full server query scope before the output cap, with `events=count()`, `firstSeen=min(event.time)` and `lastSeen=max(event.time)`, ordered by count descending. First/last values retain native event.time units (milliseconds in the supplied EDR examples); no client timestamp-unit guessing is applied to PQ cells. They are separate from the API nanosecond LOG timestamp.
- **R** connects only when necessary and retains the connection for the main menu. It reuses option 6's endpoint UUID/account picker, fixed time range, output limit and masked service-token handling. Review the final scoped query and explicitly confirm before any search submission. There is no automatic broadening to all devices.
- The incident template supplies both anchored UTC bounds instead of prompting for another time range. **B/Q/Esc/Backspace** returns from the query preview; Ctrl+C quits via the existing toolkit handling.
- Results retain the existing raw details, partial/error/cleanup indicators and JSON/CSV exporter. JSON includes preset ID/title, view, expected telemetry fields, purpose/limitations and documentation reference under `Query.Preset`.

## Everyday summaries (no extra query parameters)

All still use the selected endpoints, time window and row cap when run.

| Preset | Evidence / grouping | Important limit |
| --- | --- | --- |
| Event count by device and category | `endpoint.name`, `event.category` | Shows visible telemetry, not complete endpoint coverage. |
| Most frequent DNS requests | Device and `event.dns.request` | Includes unresolved requests; not proof of a connection. |
| Outbound connections by process and destination | `IP Connect`, explicit OUTGOING direction, process, destination IP/port | Connection attempts are not necessarily successful; network telemetry is not all traffic. |
| Failed logins by user and device | Explicit `event.login.loginIsSuccessful=false`, user and failure reason | Missing booleans are not failures; fields vary by OS/policy. |
| PowerShell and script interpreter executions | Process Creation, launched interpreter and command line | Uses `tgt.process` for the launched process; ordinary administration also matches. |
| Executions from temporary/download folders | Launched image path and command line | Common Windows Temp/Downloads and Linux /tmp,/var/tmp fragments only; not all localised/custom paths. |
| Service and scheduled-task activity candidates | Task events, sc.exe/schtasks.exe process creations, service registry paths | Not a complete service audit. Commands can be read-only and attempted changes can fail. |
| IIS worker process child executions | Process Creation with creator `src.process.name=w3wp.exe`; group launched child/command line | Direct recorded children only; neither a match nor an empty result establishes compromise/safety. |

## Investigation templates

| Preset | Parameters | Matching behavior |
| --- | --- | --- |
| Domain / DNS | Domain, Exact/Contains | Recorded DNS request string. Contains is a substring search; no automatic URL/proxy search or domain-boundary inference. |
| IP address | IPv4/IPv6, Both/Source/Destination | Exact source/destination fields; no subnet/range scan. Equivalent IPv6 strings can be represented differently by telemetry. |
| File hash | MD5/SHA-1/SHA-256 hex | Detect algorithm by validated length; source/target process-image and target-file hash fields. |
| Process name or path | Text | Substring in source/target names and image paths, including associated telemetry. Available ancestry stays in raw details; no inferred process tree. |
| Command line | Text | Literal substring in source/target command lines; no encoded-content decoding. |
| User activity | Recorded identity | Exact login/source/target user fields; DOMAIN\\user, UPN and bare names are not automatically equivalent. |
| File/path activity | Path/filename fragment | Target-file and source/target executable image paths; includes available file/execution telemetry, not arbitrary command-line arguments. |
| Parent → child | Creator executable, launched executable | Exact names for a Process Creation event; `src.process` is the creator and `tgt.process` the launched process. |
| Activity around an incident | UTC timestamp ending Z, 1–1,440 minutes on each side | All visible activity for selected devices in a fixed window; rejects a window ending in the future rather than clipping it. |

All presets show their expected fields, purpose, limitations and supplied documentation reference. Field availability depends on agent version, OS, collection policy, ingestion, retention and token/licence scope. No matches is not proof of absence. Matching a preset is not a malicious verdict. Server-side query/field compatibility still requires live console validation.

## Parameter and API boundary

Parameter values are validated and JSON-style quoted as S1QL/PowerQuery string literals, with quotes/backslashes escaped. A single-pass placeholder replacement preserves user text literally, even if it contains another placeholder. Enum choices select only predefined operators/directions; IPs reject abbreviated IPv4, hostnames, scope IDs and prefixes; hashes must be exactly 32/40/64 hex digits. Control characters, blank required strings and excessive lengths are rejected. No input is passed to Invoke-Expression or interpreted as PowerShell/query commands. Text matching is not a user-supplied regex.

Only reviewed built-in filters/grouping fields generate query syntax. Queries use documented S1QL 2.0 operators and PowerQuery group/sort commands from the supplied Operations Center help, with concrete process, DNS, login, network, file and scheduled-task field examples. None uses legacy Deep Visibility, joins, unions, ingestion or lookup writes. Execution retains option 6's SDL Query API View permissions, scoped accounts/UUIDs, time/row/request limits and session-owned query cleanup. Copying is deliberately unscoped and does not submit anything.

## Maintenance and tests

`queries/catalog.json` is the canonical data source. `tests/Sync-S1.ps1` generates `modules/QueryCatalog.ps1`, embeds it with `modules/QueryLibrary.ps1` into the standalone toolkit and refreshes the launcher checksum. Update catalog metadata alongside any filter change. The Windows/M365 scripts and SQL library are not changed.

`tests/Test-S1QueryLibrary.ps1` checks catalog coverage, all presets through the real scoped plan builder, string injection/escaping, typed parameters, hash mappings, UTC windows, offline browsing, shared session connection, preset metadata and declining execution confirmation. Together with `Test-S1.ps1` and `Test-S1Events.ps1`, it runs on Linux and Windows PowerShell 7 using synthetic data, with no customer console/token or remote queries. PowerShell syntax tests cannot validate the server's query dialect or tenant field availability; test each preset against your console before treating it as a dependable investigation shortcut.
