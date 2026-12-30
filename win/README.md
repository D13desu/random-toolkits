# Windows Toolkit

Interactive Windows diagnostics, inventory, troubleshooting, and repair tools in one PowerShell menu.

## Run

```powershell
irm https://tools.d0xd.com/win | iex
```

Requires Windows PowerShell 5.0 or later; PowerShell 5.1 or 7 is recommended. The toolkit does not install modules or elevate itself.

## Controls

- Use arrow keys and Enter, or type a menu number.
- Use **B**, **Esc**, or **0** to go back.
- Esc, Backspace, Q and B go back from menus; Backspace cancels pending numeric input. The main menu stays open when a back control is pressed; use **Ctrl+C** to quit the toolkit immediately.
- Main-menu identity, network, hardware, OS, and security summary lines use distinct high-contrast colors.
- Lists may offer **F** to filter, **R** to refresh, and **N/P** to change pages.
- Unavailable tools remain visible with their missing requirement.
- Category menus keep labels concise; runtime text is shown only when PowerShell 7 or newer is required.

## Tools by menu

### 1. Computer and user details

- Current identity, SID, authentication type, administrator token, and group memberships.
- Manufacturer, model, domain/workgroup membership, CPU, memory, fixed storage, Windows version, architecture, last boot, and uptime.
- Internet-route private IPv4 and public IP summary.
- Main header device uptime, formatted as days/hours/minutes for quick restart context.
- Main header security summary with active Defender product/signature versions, or registered third-party antivirus names when Defender is passive.
- Main header elevation/runtime, AD or workgroup and Microsoft Entra device-join state (excluding user workplace registration), active route adapter, gateway, link speed, VPN indication, resource percentages, restart state, firewall, BitLocker, Secure Boot, TPM, and VBS summaries.

### 2. Network

- Adapter, IP, gateway, DNS, and MAC overview.
- Gateway/host connectivity and TCP port checks.
- IPv4 device and TCP-port discovery with numbered interface selection, automatic multi-interface scopes, manual ranges, and optional IEEE vendor lookup.
- Active TCP/UDP connections with PID, process, and executable path.
- **Network > Connectivity and adapters > SMB diagnostics**: client connections, mapped drives/UNC paths, client signing/encryption/guest configuration, multichannel paths, local Windows-server sessions/open files/shares/share permissions, SMB event logs and a local/UNC filesystem ACL inspector. Views are read-only, searchable and show full cached details; inventory views refresh with R. Missing cmdlets, failed queries and successful empty results are distinguished. Connection identities never expose passwords. Client results depend on logon/elevation context; server views query THIS Windows server and cannot enumerate Synology-wide sessions/handles. Open counts are aggregates, and ACL entries are not a calculated effective-access result. Server sessions/open files require Administrator. Event logs are never enabled/cleared and no handles/connections/ACLs are changed.
- DNS lookup, routing table, proxy, and firewall status.
- Active Directory membership, DC discovery, DNS, secure channel, time, SYSVOL/NETLOGON, Kerberos identity, DC service ports, LDAP RootDSE, FSMO roles, replication, selected DCDiag tests, recent DC events, site/subnet mapping, targeted user/computer diagnostics, SPN queries, and per-resolver AD DNS checks.
- Confirmed repairs: renew DHCP, flush DNS, repair member trust, and resync time.

### Packet Monitor (pktmon)

**Network > Connectivity and adapters > Packet Monitor (pktmon capture and exports)** wraps Windows' built-in Packet Monitor. Administrator is required. No download or packet-capture driver installation is performed. Native help is checked for modern capture/conversion syntax; unsupported actions are disabled or report the native error.

- View native status, filters, components and counters.
- Capture for 5–600 seconds (default 30), with early stop using Enter/S/Q/Esc/Backspace. Choose NICs or all stack components and all matching packets or drops only. Defaults are 128 bytes/packet and a 64 MB circular ETL; full-packet capture is available with 0. Even the default packet bytes can include payload, credentials and personal information.
- Capture uses current machine-wide filters unchanged. With no filters, all traffic in the chosen scope is eligible. Multiple filters are OR-ed; criteria within one filter are combined. Preview shows native status/filter scope and the local output path before confirmation.
- Add a uniquely named `d0xd_…` filter for an IP/CIDR, transport and/or TCP/UDP port. Global filter edits are explicitly confirmed and can affect an existing native capture. Existing filters are preserved. Native help determines removal scope. If named removal is available, remove one filter added in this wrapper session. On builds that only support removing **all** filters, the cleanup action previews native status and the full filter list and requires typing `CLEAR`; it includes other tools' filters and can broaden an active capture to all traffic. A changed filter list after preview blocks clearing. Captures never clear filters automatically. Added filters remain until explicitly removed, including after leaving/relaunching the toolkit; remaining names are printed on return.
- Managed captures use a unique local directory under `%LOCALAPPDATA%\Random-Toolkits\win\captures` by default, or another chosen local directory. UTC metadata, filter output, start/stop results and settings are saved beside the ETL in `capture.json`. Circular logging overwrites old packets when full. Files remain for analysis and are outside the toolkit cache-cleanup targets. UNC and reparse-point destinations are rejected.
- Stop attempts after timeout, early return or Ctrl+C require the unique capture filename to appear in native status. An unconfirmed or failed stop is reported; it is not called a finalized capture. A separate **Stop current machine-wide capture** action shows status and requires confirmation because it can stop collection begun elsewhere. A named mutex serializes toolkit changes, but cannot coordinate other native pktmon operators; concurrent external changes can race with filename checks. Forced termination or a host crash can leave pktmon active: inspect status and stop explicitly when appropriate.
- Convert a **stopped** local ETL to PCAPNG, drop-only PCAPNG, text or text statistics. A read handle rejects an actively written source during conversion. Outputs have unique filenames and SHA256 hashes; source ETL is retained. Conversion has a 120-second native-command budget; failed/partial conversion output may remain. PCAPNG loses drop reasons and component-traversal metadata, and normal export omits drops. Retain the ETL and use drop-only/text/statistics output when needed. Nothing is uploaded or opened automatically in another application.

Reference: [Microsoft pktmon commands](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/pktmon). Tests mock capture/filter/conversion operations; Windows CI checks native help/status/filter listing only, never packet collection or filter changes.

**Network > Connectivity and adapters > RPC endpoint and connectivity diagnostics** resolves a selected host, tests TCP 135 on one explicitly displayed IP address, then queries its RPC endpoint mapper with built-in Windows RPC APIs. DNS failures, TCP failures/timeouts, enumeration errors (including access denied) and successful empty/partial results are separate. Enumeration is bounded to 256 entries / a 15-second loop budget with 3-second native call timeouts. Results show interface UUID/version, protocol, advertised endpoint and annotation; select an entry for its complete binding and an optional confirmed TCP handshake to that port on the originally selected IP. Named-pipe/local endpoints are displayed without automatic probes. Reachable ports do not establish RPC authentication or application operation success. No downloads, service changes or firewall changes are performed.

**Network > Active Directory and time > Replication Health (forest diagnostics and report)** adds the eight-option read-only replication health module: quick/detailed checks, queues/topology, DNS, time, selected-source DC-to-DC RPC, full timestamped report and Return. It reuses existing RPC enumeration and JSON/CSV exports, preserves raw localized evidence and reports missing/partial checks as UNKNOWN. Source-DC identity is verified before connectivity tests; unavailable WinRM never becomes a local substitute. See [AD Replication Health: scope, requirements, safety and limits](AD-REPLICATION-HEALTH.md) and the [Windows changelog](CHANGELOG.md).

### 3. Power and device health

- Battery and laptop detection, active power plan, sleep states, and sleep blockers.
- NIC power-saving settings, disk headroom, uptime, and restart indicators.
- Confirmed changes: select an existing power plan or disable supported NIC sleep settings.

### 4. Storage

- Disk Usage 1.3.1 with automatic MFT or native scanning, modified dates and times, available space, live refresh, and clean rescans.
- Compatibility disk scanner for drives, folders, and files sorted by size.
- **Shadow copies / file recovery**: choose a local volume and existing VSS snapshot with arrow keys, browse folders, search filenames and copy a selected file into a fresh recovery folder. See [shadow-copy recovery: scope and limitations](SHADOW-RECOVERY.md). Requires Administrator and PowerShell 5.1+. Snapshot access is read-only; nothing is restored in place.

### 5. Printing

- **Diagnose selected printer** combines current queue/job status with CIM device conditions, local driver and port configuration, bounded endpoint checks, PrintService events and relevant local spooler/process failures. The selector marks the current account's Windows default with **[Default]** and initially highlights it; arrows, Enter and filtering still allow any queue. Unknown/ambiguous defaults or a default outside the visible list are explained without guessing. This does not change Windows' default printer. Choose a visible queue and a 1-hour, 24-hour or 7-day lookback. The filterable arrow menu labels **Reported** Windows/device signals, **Observed** current conditions, **Likely** inferences, **Context** requiring verification and **Unknown** when no cause can be established. It never guarantees a root cause from a generic error flag.
- RAW checks use the configured port; LPR checks TCP 515; recognized IPP/IPPS/HTTP(S) port URIs use their endpoint. TCP checks include name resolution and time out after 2.5 seconds; an open port does not prove successful printing. WSD, USB, virtual, unknown and pooled ports are not treated as RAW/9100. URI credentials/path/query and SNMP communities are excluded from configuration snapshots; credential-bearing URIs are not probed. SNMP monitoring settings provide a hypothesis only; no SNMP query or setting change is made.
- Shared queues identify the print-server boundary. The client cannot establish server-side jobs, logs or physical printer status; run the diagnostic on the server for its local queue. No automatic remote-server log queries or guessed physical-port probes are made.
- Events include PrintService/Admin and Operational, relevant Application Error/Windows Error Reporting crashes and spooler service failures. Operational logging is never enabled automatically. Candidate records are capped at 200 per source before name correlation, with a 4 MiB XML budget and 1 MiB per-record guard. Missing/disabled channels, retention gaps, malformed events and caps remain visible. Exact structured name matches, weaker message-only matches and non-printer-specific crash/service context are distinguished. Named job IDs are retained and compared with current jobs; IDs can be reused and this is not definitive historical job correlation. Raw message/XML remain available, with Win32/supported HRESULT code descriptions when identifiable.
- `R` shows coverage, `D` source data and event XML, `T` refreshes the queue configuration/report, and `E` exports JSON or CSV to a new file. JSON includes jobs, users/document names, raw event text/XML and coverage; CSV contains finding rows only. Keep exports in an appropriate location. Up to 100 current jobs are retained; access context affects visibility. CIM operations request a 10-second timeout, but spooler/event APIs can exceed soft limits. No jobs, printer settings, services or logs are changed and no test page is sent by diagnosis.
- Installed printers, queues, jobs, ports, drivers, spooler status, and printing events.
- Confirmed change: start or restart the Print Spooler service.

### 6. Group Policy

- Applied user and computer policy results.
- Group Policy event log browser.
- Confirmed changes: scoped user or computer policy refresh.

### 7. Event Logs

- Directories separate end-user device, server/infrastructure, automation, and security event presets.
- Presets cover common Windows, PowerShell, Wi-Fi/wired networking, Hyper-V, clustering, Defender, Update, Group Policy, printing, scheduled-task, Remote Desktop, Code Integrity, and BitLocker logs.
- Custom log selection, time/event/severity/provider/message filters, paging, full messages, and XML details.

### 8. Registry tweaks

- Separate end-user device and server menus to make registry scope explicit.
- End-user devices: inspect, apply, or reset classic Outlook PST/OST size limits.
- End-user devices: force outbound Remote Desktop client connections to TCP only, or reset automatic UDP/TCP selection.
- End-user devices: inspect, apply, or reset the Remote Desktop redirection warning compatibility setting.
- Servers: force inbound Remote Desktop Session Host connections to TCP only, or reset automatic UDP/TCP selection.
- Changes create a `.reg` undo file before writing.

### 9. Health dashboard

- Read-only summary of storage, servicing/restart indicators, services, crashes, update failures, power, NICs, network configuration, and AD membership.
- Optional live gateway, DNS, and member secure-channel checks.
- Findings link to the relevant diagnostic or repair menu.

### 10. Startup apps and scheduled tasks

- Startup entry inventory and executable-path assessment.
- Scheduled-task state, result, account, action, and trigger details.
- Task Scheduler events and shortcuts to Windows management interfaces.
- Inventory is read-only; it does not run, disable, or delete entries.

### 11. Services

- Local service state, startup mode, executable, account, description, and dependencies.
- Service Control Manager event lookup.
- Confirmed changes: start, stop, or restart a service. Stop and restart refuse active dependents.

### 12. Windows repair centre

- DISM CheckHealth and ScanHealth.
- SFC verify-only.
- Confirmed repairs: DISM RestoreHealth and SFC scannow.
- The toolkit does not reboot automatically or reset Windows Update components.

### 13. Microsoft Sysinternals Live

- Microsoft-hosted shortcuts for Process Explorer, Process Monitor, Autoruns, TCPView, RAMMap, WinObj, VMMap, DebugView, AccessChk, Disk2vhd, AccessEnum, ShareEnum, Handle, and PendMoves.
- AccessChk (option 9) prompts for a user/group, absolute file/folder path, all/read/write access and optional recursion. The account defaults to the summary identity: Enter uses the current account, a bare username inherits its domain, and a full `DOMAIN\user` or UPN overrides it. Explicit well-known principals such as Everyone remain unchanged. It runs with those arguments in the current console and pauses so results remain visible. R/W indicate read/write; verbose output lists specific rights. B cancels at any input prompt. It does not change permissions or accept the EULA automatically. UNC checks do not separately establish SMB share permissions; errors or empty filtered output must not be interpreted as proof of denied access.
- AccessEnum (option 11) opens its GUI to scan a folder or Registry path and compare read/write/deny permissions.
- ShareEnum (option 12) opens its GUI to browse network shares and their permissions. Results depend on network discovery and the current account's access.
- Handle (option 13) prompts for a file/folder name or path fragment, displays matching processes and owning users, and pauses before returning. Requires an Administrator session; no close-handle action is exposed.
- PendMoves (option 14) displays pending boot-time file moves/deletions in the current console, reports the exit code and waits for Enter. It runs with no arguments; no operations are scheduled or cleared. An empty list does not rule out other reboot requirements.
- AccessEnum uses Microsoft's x86 binary on x64/ARM64; ShareEnum uses x86 on ARM64 because no native ARM64 builds are published for these GUI tools. Windows emulation support is required. Handle uses the native architecture binary.
- Tools run from Microsoft's network share; the toolkit does not download, install, or cache them.

### 14. Windows Security

- Microsoft Defender protection and detection history, plus registered antivirus providers.
- **11 — Browser inspection**: read-only Chrome, Edge and Firefox evidence for the current account; see scope and limitations below.
- TPM, Secure Boot, VBS/Credential Guard, code integrity, BitLocker, audit policy, and firewall status.
- Security and Microsoft Defender event browsers.
- Security views do not reveal BitLocker recovery keys. **7 — Audit policy / NPS controls** adds explicitly confirmed changes to the Network Policy Server system audit subcategory only.
- View current NPS success/failure flags, enable both, enable failures only, disable both, or restore a saved pair of flags. Requires Administrator. The localized subcategory is selected by GUID `{0CCE9243-69AE-11D9-BED3-505054503030}`; exact flags are read through Windows AuditQuerySystemPolicy without relying on translated labels.
- Before each change, exact current flags are saved under `%LOCALAPPDATA%\Random-Toolkits\win\audit-policy\nps`. Snapshot creation must succeed before `auditpol /set` runs. Restore accepts only this machine's NPS snapshots and first saves the current flags. It never restores a whole audit policy. Result records retain read-back verification; failure or mismatch is reported without automatic rollback.
- Domain GPO, legacy category policy or another administrator can override these settings. The menu shows IAS service and advanced-policy override context without changing either. These controls affect Windows **Security** events, separately from NPS text-file/SQL accounting, and cannot recover earlier events.
- Browse the latest 200 NPS Security events from the past 24 hours: **6272** granted, **6273** denied and **6274** discarded. Details preserve reason codes, account, network policy and original Windows message/XML. The RADIUS client (NAS/AP/server) is labelled separately from the calling station. Missing permissions, retention and the record cap can omit events; empty results are not proof of no failures.

### 15. Windows Update

- Update service state, configured policy, Windows Update Agent history, installed hotfixes, and reboot indicators.
- Optional confirmed search for applicable updates using the configured update service.
- **8 — Hide or restore a driver update** provides equally visible Hide and Restore actions using Windows Update Agent's reversible `IsHidden` flag. Requires Administrator and an explicit scan, then shows the exact title, identity/revision, model/hardware details and a transparently labelled version from the title where available before confirmation. WUA does not always expose a separate version number; unavailable versions are not guessed.
- Both lists contain only non-installed, non-mandatory **driver** offers; software/security/cumulative updates are excluded. The selected ID/revision and metadata are revalidated immediately before changing only that offer; a separate fresh search verifies the resulting visibility. A failed/incomplete scan is not an empty list. An unsuccessful post-change verification reports uncertainty and asks for a rescan; it does not silently roll back.
- Uses the configured update service without changing WSUS/MDM/group policy, search source or driver-update policies. Hidden offers that are no longer applicable or are superseded may not appear in the restore list. Managed policies can reject or override visibility settings.
- Hiding an offer does **not** uninstall an installed driver or block a newer version from being offered. The toolkit does not accept licenses, download/install/uninstall updates, change services, or reboot.
- Reference: [WUA IsHidden](https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nf-wuapi-iupdate-put_ishidden), [mandatory updates](https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nf-wuapi-iupdate-get_ismandatory).

### 16. Certificates and TLS

- Local-machine and current-user certificate health for Personal and Web Hosting stores, including expiry, private-key presence, EKUs, algorithms, and key size.
- SNI-aware remote TLS tests with the negotiated protocol and cipher, certificate identity, hostname policy result, Windows chain status, and separate TCP/TLS timings.
- Certificate-chain validation from a store thumbprint or public `.cer`/`.crt` file, with optional online revocation checks.
- HTTP.sys SSL binding audit that correlates certificate hashes with the Local Machine certificate store.
- Readiness summary plus Schannel, CAPI2, and certificate-lifecycle diagnostics.
- Diagnostics do not export private keys, change bindings, enable event channels, or alter Schannel configuration.

### SQL queries in the browser

The SQL Server snippet library has moved to the [browser query builder](../sql-query/README.md) at `https://tools.d0xd.com/sql-query/`. It retains all 35 templates, parameters, operational notes and modification warnings, with a live preview and copy controls. The Windows CLI no longer embeds or displays this copy-only library.

### 99. Toolkit cleanup

- Preview and remove recognized toolkit temporary packages, reports, test fixtures, and download caches.
- Cleanup is limited to known toolkit data and requires confirmation.

## Safety

- Actions that change the system are identified, require their normal Windows permissions, and ask for confirmation.
- The toolkit does not automatically join or leave a domain, reset the network stack, alter service startup types, or reboot Windows.
- The disk helper is downloaded only when selected and is verified against a pinned SHA-256 checksum.
- Sysinternals shortcuts run Microsoft-hosted executables and may show their own elevation or EULA prompts.
- Review remote scripts before execution.

## Local use

```powershell
.\win\Windows-Toolkit.ps1
.\win\Windows-Toolkit.ps1 -Check tcp -Target localhost -Port 443
.\win\Windows-Toolkit.ps1 -Check quick -Target example.com
```

## Startup feedback

The interactive launcher displays `Loading tools...` before collecting the complete system summary. All existing startup checks and header fields remain enabled. The message appears after the script has downloaded and starts executing.

### Windows Update registry presets

**Registry tweaks > Windows Update pause/resume** provides preview/apply actions for the active entries in [Aetherinox pause-windows-updates 1.6.0](https://github.com/Aetherinox/pause-windows-updates/releases/tag/1.6.0). The `.bat` utility and commented registry examples are not executed or included. Preset data is embedded; no upstream downloads happen when applying it.

- **Pause** writes 23 values, including pause timestamps from 2025-01-01 through 2051-12-31, maximum pause days, active hours, Windows Update Medic startup/recovery settings, automatic-update/restart policy, `UseWUServer=0`, and driver-update exclusion.
- **Resume** applies the upstream 26-entry resume preset, including removing pause timestamps and restoring its selected Medic/update/driver settings. It is **not a restore to previous values or guaranteed Windows defaults**: it retains some overrides and does not restore `UseWUServer`.
- Both actions require administrator access, show the changes, ask for confirmation, save existing String/DWORD/Binary values (or record their absence) to a UTF-16 `.reg` undo file under `%LOCALAPPDATA%\Random-Toolkits\registry-backups`, then verify registry read-back. `-WhatIf` and cancellation make no registry changes. Backup failures stop before registry writes; subsequent failures report possible partial application and the undo path. Import the undo file as administrator to restore the saved values.
- Pausing includes security updates. The presets can conflict with domain/MDM/WSUS configuration. Protected service keys may deny writes; the toolkit does not change ownership, ACLs, service runtime state or scheduled tasks, and does not reboot. A successful read-back is not proof that Windows will honor the pause or resume updates. Validate behavior on the target Windows build; managed policies can reapply values.

Release assets verified against published SHA-256: pause `6dfe36e0e6ee17f15029b935ef1c7e6560e7db1e6437dba0d9c368fbf5c87160`; resume `81928ce7f4fac0fa40d9859c5ac392caeb4fce490bc355293935afb017138d3f`. Source attribution: Aetherinox, [MIT license](https://github.com/Aetherinox/pause-windows-updates/blob/1.6.0/LICENSE).

Category menus fit their options below the full system summary. Use arrows and Enter to select, PgUp/PgDn to change pages, Home/End to jump, or a number and Enter to open any option, including one on another page. Same-page movement repaints only the selection.

### 17. File and content search

Choose **PowerShell** (built in, no download) or **ripgrep**. Both offer recursive file-name wildcard search and line-oriented content search, literal or regex, ignore-case by default, file filters, hidden/system inclusion (default yes), optional binary-as-text, full paths and line numbers. Reparse-point roots and descendant links/junctions are skipped. The result browser has filtering, details, coverage/errors and JSON/CSV export. Exports never overwrite existing files; CSV prefixes formula-like cells, while JSON retains original values and coverage metadata. Searches do not alter source files.

PowerShell uses bounded-time .NET regexes and streams UTF-8/UTF-16-BOM text. Legacy/invalid encodings can produce a reported decode error; binary-as-text uses UTF-8 replacement decoding and is not an exact arbitrary-byte grep. Binary detection samples the first 8 KiB for NUL bytes, exempting BOM UTF-16. No search can guarantee complete access to locked/protected/changing files. Names use PowerShell wildcards; content uses .NET or ripgrep's native Rust regex syntax. ripgrep globs apply to relative paths; PowerShell file filters apply to basenames. Regexes/features are not identical between engines.

Loaded results are capped at 1,000, previews at 4,096 characters and content files at 50 MiB. Both engines have a 120-second limit; PowerShell additionally caps enumeration at 100,000 entries. The timeout is checked between PowerShell filesystem/line operations, so a blocked filesystem or long read can delay cancellation. Ripgrep runs once per search, with asynchronous stdout/stderr draining and process cleanup on interruption. Ignore files/config are bypassed (`--no-ignore`, `--no-config`); links are not followed. Native binary/oversize skips are not individually counted; the coverage screen states this. Narrow the folder/filter when a limit is reached. Ctrl+C interrupts the toolkit.

The ripgrep engine first uses an existing `rg.exe` application on PATH and shows its path (trusted as an existing local installation). Otherwise it asks before downloading the official portable **14.1.1** x64/x86 MSVC package from [BurntSushi/ripgrep](https://github.com/BurntSushi/ripgrep/releases/tag/14.1.1). ARM64 systems can use an existing native install or PowerShell; a portable ARM64 download is not offered. Archive SHA-256 pins were cross-checked against the official `.zip.sha256` assets; extracted executable hashes are also pinned and rechecked on cache reuse. Only the exact `rg.exe` entry is extracted.

Cache: `%LOCALAPPDATA%\Random-Toolkits\win\cache\ripgrep\14.1.1\<architecture>\rg.exe`. No admin elevation, installation or PATH change. Download/extract staging files are removed. A hash mismatch blocks use. **Toolkit cleanup → Download caches** previews and removes the portable cache using the existing reparse-point, age and modification safeguards; a newly downloaded cache can be retained by the 10-minute age safeguard. Existing PATH installations are never removed.

PowerShell searches print each filename or matching line immediately as it is found, with a running match number and full path/line number. Terminal control characters are stripped for display; retained/exported search text is unchanged. The final summary waits before opening the normal browsable/exportable result list, leaving live output visible until you continue. Programmatic calls are quiet unless `-Live` is specified and still return one structured snapshot.

### 18. File lock finder

Dedicated structured view of Sysinternals Handle matches: process, PID, handle value, type and matched path. Administrator terminal required; no automatic elevation. Enter a case-insensitive name/path **fragment**, not a wildcard. An open handle does not necessarily block deletion/replacement, and a process can exit or reuse a PID/handle immediately. No results is not proof that a file is unlocked. No close-handle flags, process termination or other remediation are exposed. The existing basic Sysinternals Live Handle wrapper remains available separately.

Use an existing Microsoft-signed Handle executable or explicitly approve a portable download from `https://download.sysinternals.com/files/Handle.zip`. New downloads require pinned archive and executable SHA-256 plus a valid Microsoft Authenticode signature. The official package was inspected for its 5.0 x86/x64/ARM64 executables and TSV headers; no downloaded Windows executable was run during development. Because the upstream ZIP is mutable, an update that differs from the pins fails closed until reviewed. Cached executables are hash/signature checked again; existing PATH versions require the valid Microsoft signature. Native EULA prompts remain enabled; accepting one may persist Sysinternals EULA state and the tool may load its inspection driver. No `-accepteula`, `-c` or `-y` is supplied.

Cache: `%LOCALAPPDATA%\Random-Toolkits\win\cache\handle\5.0\handle[64|64a].exe`. No PATH change. Toolkit cleanup → Download caches recognises this cache and applies its normal reparse-point, recent-file and modification guards. Existing PATH installations are not removed.

Output is bounded to 120 seconds (including a native EULA prompt), 5,001 lines and 2 Mi characters. Cancellation cleans up the inspection child process. Unknown/malformed output, access errors, nonzero exits and truncation remain diagnostics, not clean empty results. JSON export includes raw output and coverage diagnostics; CSV contains result rows only. Source-file contents are not read by this wrapper.

### 19. Recent changes timeline

Choose 24 hours, 7 days or 1–2,160 custom lookback hours. Read selected retained events from MSI Installer, Windows Update, Service Control Manager (service installation/start-type), Kernel-PnP Configuration and UserPnp driver installation. The timeline is sorted by UTC event time, with original log/provider, event/record IDs, computer, formatted message and XML preview retained. Browse compact two-line entries (UTC/category/action, then subject/change) using the common arrow browser. Page size adapts to terminal height after reserving header and control rows. Press Enter for full source identifiers, message and XML, or filter, export JSON/CSV and refresh the same window. No event logs are enabled, cleared or reconfigured.

Each source is capped at 500 newest matching records (maximum 3,000 across the six queries). Coverage reports enabled/missing/denied/empty/capped sources and oldest-retained-event evidence. Retention gaps and unknown retention lower completeness. A refresh replaces prior data, including after errors. Event IDs are observations: device start/configuration is not proof of a new driver package; many non-MSI and portable software changes are not recorded here; service coverage is not every registry/configuration change. Empty results cannot establish that nothing changed. Provider message resources can be unavailable; XML/metadata remain evidence where available. UTC timestamps reflect the event log/system clock, not a causal ordering guarantee.

Exports can contain sensitive local paths, process names, software and system information; they remain local until explicitly saved/shared. JSON includes source coverage; CSV neutralises formula-like cells and contains loaded rows only.

Timeline presentation: colored SOFTWARE/UPDATE/SERVICE/DEVICE/DRIVER badges, action labels and subject-first summaries make changes easier to scan. Service event 7040 shows old → new start type only when both values are present in named XML fields. Green marks reported installation success, yellow change/restart, red failure/problem and magenta removal; colors are event descriptions, not security verdicts. Unknown events remain neutral. Details show the readable message and source identifiers, with X for XML. Original event evidence is preserved in exports.

### Browser inspection (Windows Security → 11)

Collect current-account Chrome and Edge standard `Default` / `Profile N` folders, Firefox profiles referenced by its default `profiles.ini`, selected browser registry policies (HKCU/HKLM, 32/64-bit views), and browser shortcuts in current/public Desktop and Start Menu Programs folders. The header identifies the account running the toolkit: elevation with a different administrator account inspects that account, not the interactive user's browser. Other users, portable/custom Chromium roots, Guest/System profiles, pinned taskbar shortcuts and other browsers are outside scope.

Chrome/Edge findings include stored homepage/startup/search settings, site notification permissions, extension preference metadata and on-disk manifest versions/permissions. Old extension files can remain after an update or disabling an extension; stored state does not establish runtime state. Firefox includes allowlisted literal preferences from `prefs.js` / `user.js` and add-on metadata from `extensions.json`. JavaScript, extension packages and browser executables are never executed. Localized extension name placeholders remain literal. Policies can be legitimate enterprise controls; policy precedence and actual effective settings are not resolved.

REVIEW flags allowed notification origins, configured policies and shortcuts with arguments or unexpected named targets; these are investigation cues, not malware verdicts. Inspect the complete source/value with Enter, filter by browser/profile/name/value, view coverage with C, or export with E using existing non-overwriting JSON/CSV conventions. JSON preserves coverage and limitations; CSV contains loaded rows with spreadsheet formula protection. URLs and local paths may be sensitive. Cookies, passwords, browsing history and browser sessions are not collected.

No dependency is installed. Firefox per-site notification permissions (`permissions.sqlite`), compressed search configuration (`search.json.mozlz4`) and installation-specific `distribution/policies.json` are explicitly unavailable. Registry policies cover selected relevant settings, not recommended/nested subkeys or a resultant policy calculation. Missing, denied, locked, malformed, oversized and unsupported sources appear in coverage; empty findings never certify a clean browser. Live files are not an atomic snapshot and Chromium protected preference integrity is not verified.

Reads are limited to 4 MiB per text file; collection checks a 30-second budget between operations, 1,000 reads and 2,000 findings. Standard Chromium root enumeration is capped at 30 entries, extension IDs at 200 with up to 10 on-disk versions each, and Firefox profiles at 20. Preference add-on/notification lists and policy lists cap at 201 entries and mark truncation. Shortcut traversal caps each directory at 200 entries and each root at 1,000 entries / four levels; only existing local `.lnk` files up to 1 MiB are opened through WScript.Shell without Save, launch or an explicit Resolve call. Filesystem/COM calls can delay cancellation or the budget on a blocked system. Reparse-point, UNC and out-of-scope profile paths are skipped. Missing COM support is reported without installing anything. Restarting this inspection is a new collection; original profile files are never modified.

### 20. Hyper-V troubleshooting

Run on the actual local Hyper-V host with the Hyper-V PowerShell management module available. No dependencies are installed. This first version has no remote-host selection or automatic cluster-owner redirection. The selector shows host, VM name, state and immutable VM ID; use arrows + Enter, filtering and R to refresh. Inventory is capped at 500 visible VMs. The selected ID and local host are queried again before collection/actions; a missing, moved or ambiguous VM is rejected. Diagnostics need the corresponding Hyper-V/event/storage permissions; saved-state removal requires an Administrator session using the existing privilege helper.

1. **VM failure diagnostics** collects reported VM state/status and configuration locations, VMMS service status, and the newest 200 events per VMMS/Worker Admin log from the last 24 hours. Exact GUIDs in structured event data attribute events to the VM; localized message/name substrings are not used. Up to 20 other warning/error events per log are explicitly labelled HOST CONTEXT, not attributed to the VM. Event severity is historical, not a current health verdict. Some event schemas cannot be correlated; caps, permissions, retention, XML/message errors and disabled/unavailable logs can omit evidence. Message/XML limits are 16/64 KiB. No event log is enabled or cleared.
2. **Disk and checkpoint-chain inspection** reads active disk attachments and up to 128 checkpoints and their disk attachments, then follows reported parent paths (up to 32 nodes per chain). Show file/virtual sizes, formats/types, parent paths, identifiers and containing-volume free space where available. Cycles, missing paths, metadata/in-use/access errors and unsupported pass-through/SMB/device paths remain explicit evidence or UNKNOWN coverage. Up to 128 attachments per VM/checkpoint, 256 roots, 2,000 findings and a 30-second budget checked between calls bound collection; native calls can delay cancellation. There is no orphan AVHDX filesystem scan, parent-identifier validation, guest filesystem check or estimate of merge space. An accessible chain is not proof of disk integrity or safe repair. No disks are mounted, merged, resized, deleted or modified.
3. **Remove saved state** lists Saved/SavedCritical VMs only. The preview identifies the host, VM name/ID/state and exact operation; saved memory/device state and unsaved guest work will be lost, while virtual disks are not rolled back. Type the full VM ID, then respond to Hyper-V's native confirmation. The VM is re-resolved by ID and its state must still match after typed confirmation. No VM is started afterward. Post-state is reported without assuming that declining the native prompt succeeded or that the VM is healthy. State revalidation reduces races but cannot make concurrent administrator/cluster changes atomic. The internal wrapper supports `-WhatIf`, which performs no mutation or confirmation input. No blanket confirmation bypass is used.

Enter opens detailed evidence, E exports through the existing non-overwriting JSON/CSV helper, and C shows collection coverage and limitations. JSON includes coverage; CSV contains result rows and spreadsheet formula protection. Reports can include sensitive VM names, storage paths and event data. Collection is read-only except the separately confirmed saved-state and emergency worker actions. Existing Event Logs → Servers and infrastructure presets remain available for broader Hyper-V log browsing.

Command syntax was checked against Microsoft documentation: [Remove-VMSavedState](https://learn.microsoft.com/en-us/powershell/module/hyper-v/remove-vmsavedstate), [Get-VHD](https://learn.microsoft.com/en-us/powershell/module/hyper-v/get-vhd), [Get-VMSnapshot](https://learn.microsoft.com/en-us/powershell/module/hyper-v/get-vmsnapshot), and [Get-VMHardDiskDrive](https://learn.microsoft.com/en-us/powershell/module/hyper-v/get-vmharddiskdrive).

#### Additional Hyper-V diagnostics (options 4–6)

- **4 — Virtual disk usability test (Test-VHD)** reuses disk/checkpoint discovery and metadata inspection, then tests up to 64 distinct active/checkpoint VHD roots once each on the local host. The native Boolean is retained: true means usable under the test conditions, not verified guest filesystem integrity or safe repair/merge; false means reported not usable without identifying a cause. Exceptions (including in-use, permissions, availability or metadata errors), non-Boolean responses, unsupported paths and missing Test-VHD produce UNKNOWN coverage. No disk is mounted, repaired or changed; no VM is stopped. The native test phase has a separate 30-second budget and shares the 2,000-finding report cap, checked between calls; an individual native call may block longer. No persistent-reservation test is requested.
- **5 — Guest integration services** queries Get-VMIntegrationService for the exact selected VM object, with its current VM state shown. Retain each service's configured enabled state, operational values and localized status descriptions; ProtocolMismatch is flagged from the operational enum. Disabled services may be intentional, and stopped/saved or unsupported guests may not provide live readiness. No services are enabled/disabled or guest settings changed. Empty results, missing commands and access failures are UNKNOWN; up to 128 service entries are retained.
- **6 — VM networking report** collects up to 128 adapters belonging to the selected VM, including IDs, switch IDs, reported MAC/status/IP data, VLAN settings and up to 128 standard ACLs per adapter. Child queries use adapter objects rather than names; attached switch metadata is queried once per exact switch ID on the local host. Missing/foreign adapter identity, unavailable commands and per-adapter/switch errors remain partial coverage. Guest IPs may be stale and are never probed. A switch attachment does not prove connectivity, and zero standard ACL entries does not rule out extended ACLs, switch extensions or host/guest/upstream firewalls. Physical uplink health/configuration, effective filtering and end-to-end reachability are outside scope. Networking checks a separate 30-second/2,000-finding budget between calls; native calls can delay cancellation.

All three options use the existing arrow-key VM selector, detail/coverage views and JSON/CSV exports. Saved-state removal stays at option 3. No replication, guest lifecycle or checkpoint creation controls are added.

Additional Microsoft syntax references: [Test-VHD](https://learn.microsoft.com/en-us/powershell/module/hyper-v/test-vhd), [Get-VMIntegrationService](https://learn.microsoft.com/en-us/powershell/module/hyper-v/get-vmintegrationservice), [Get-VMNetworkAdapter](https://learn.microsoft.com/en-us/powershell/module/hyper-v/get-vmnetworkadapter), [Get-VMNetworkAdapterVlan](https://learn.microsoft.com/en-us/powershell/module/hyper-v/get-vmnetworkadaptervlan), [Get-VMNetworkAdapterAcl](https://learn.microsoft.com/en-us/powershell/module/hyper-v/get-vmnetworkadapteracl), and [Get-VMSwitch](https://learn.microsoft.com/en-us/powershell/module/hyper-v/get-vmswitch).

#### Interpreting guest integration results

Option 5 now shows a readable summary and suggested next check for each service, with service counts in the header and JSON/CSV reports. Green **PASS / Reported OK** means only that an enabled integration channel on a Running VM reported a recognized OK operational value at collection time; no guest operation or end-to-end health test was performed. **WARNING** explains protocol mismatch, lost/no contact, degraded/transitional service status or a critical VM state. **FAIL** means the host explicitly reported a service error, not a root-cause diagnosis. Configured disabled services and stopped/saved/paused or transitioning VMs are **INFO / not assessed** where appropriate. Missing configuration, unknown VM/status names and bare numeric values remain **UNKNOWN**, with the original data preserved rather than guessed. Localized status descriptions are displayed but never used for classification.

Enter opens the original reported fields, native primary/secondary values, parsed meaning and next check. Summary counts cover collected services only; disabled services also count as not assessed. Zero services or an unavailable query does not certify a healthy guest. JSON includes structured summary metadata; CSV includes the same counts as a summary result row. Suggestions are advisory: the toolkit does not enable a service, update integration components, restart a VM or perform any remediation.

#### Hyper-V emergency actions (option 7)

**Last resort:** terminate one verified local VM worker when normal management cannot recover a stuck VM. This is equivalent to abrupt power loss: unsaved guest work is lost and guest disk/filesystem corruption is possible. It does not repair the VM. Cluster recovery policies may restart or fail over the VM; no policy or automatic recovery is changed by the toolkit.

Choose a VM through the existing filterable arrow selector, or enter its full GUID. Both paths query the same exact local VM identity and Hyper-V WMI provider (`root/virtualization/v2`, `Msvm_ComputerSystem.ProcessID`). The returned worker must be one exact PID with the System32 `vmwp.exe` image, the same GUID as its first command-line argument (supported quoted/braced layouts only), and an available creation timestamp. No broad process enumeration, substring GUID matching, arbitrary PID entry or kill-by-name fallback is used. Missing/ambiguous/inaccessible metadata or an unsupported command-line layout blocks the operation. VMMS/provider responsiveness is required; this is not a fallback for a completely unavailable management provider.

Requires Administrator and 64-bit PowerShell on a 64-bit host. Preview host, VM name/GUID/state, worker PID/creation time and cluster context. Respond to the high-impact PowerShell confirmation, then type exactly `TERMINATE <displayed-vm-guid>`; Enter or any mismatch cancels. `-WhatIf` reads/validates metadata but requests no typed input, opens no termination handle and changes no process. No VM is selected or killed automatically from a health result.

Cluster checks require a known VM `IsClustered` flag and either positively unconfigured/not-installed cluster state, or successful local-cluster role lookup by VM ID. A clustered role must have a stable Online/Failed/PartialOnline state and an Up owner on this exact host; missing tools, stopped/unreachable clusters, foreign/down owners, pending/migrating roles and inconsistent registration block the action. These checks are repeated after confirmation and after pinning the process. Revalidation reduces races but is not an atomic cluster lease and cannot prevent a subsequent concurrent recovery/migration decision.

The native gate opens one safe process handle, independently verifies its executable path and creation time at WMI microsecond precision, and checks that it is still live. The final terminate request uses that pinned handle, never a fresh lookup by PID; a PID reused by another process cannot redirect the request. Native imports load from System32 only. Handles are disposed on success/failure/cancellation. CIM calls carry five-second operation timeouts, worker-exit observation waits up to five seconds, and blocking Hyper-V/cluster/OS calls can still delay cancellation.

Return the observed worker exit and subsequent VM state through the existing evidence viewer and optional non-overwriting JSON/CSV exporter. A pending exit or native error remains WARNING/UNKNOWN and may mean termination already occurred; inspect current state before further action. No automatic retry or fallback kill is attempted. Worker exit does not prove that the VM remains off, that a new worker was not started, or that guest disks are intact. No VMMS/service termination, checkpoint manipulation, graceful guest shutdown/start command, saved-state-removal command or cluster policy change is part of this action. Reports are saved only on explicit export; Hyper-V/Windows may record events and perform their own state/recovery handling.

Microsoft references: [Msvm_ComputerSystem.ProcessID](https://learn.microsoft.com/en-us/windows/win32/hyperv_v2/msvm-computersystem), [GetNodeClusterState](https://learn.microsoft.com/en-us/windows/win32/api/clusapi/nf-clusapi-getnodeclusterstate), and [Get-ClusterGroup -VMId](https://learn.microsoft.com/en-us/powershell/module/failoverclusters/get-clustergroup). Native declarations compile in the synthetic tests; the emergency operation and native cluster/termination behavior still require validation on a disposable Hyper-V host. Automated tests never invoke these native APIs.

#### Live Hyper-V resource pressure (option 8)

Select a VM with the shared arrow-key picker. The live view targets a two-second refresh and retains only the latest 30 samples. Enter/P pauses into the existing detail/coverage/export browser; Back resumes with fresh disk baselines. Esc/Backspace/Q/B leaves sampling; Ctrl+C quits the toolkit. Noninteractive terminals collect three samples, then open the report. Sampling and native calls can delay controls; CIM operations request three-second timeouts, but Hyper-V/Storage calls are not hard-time-limited. Export the retained window explicitly; no automatic files are written.

**Scopes and units:** VM CPU is Hyper-V's GUID-scoped `Get-VM.CPUUsage` gauge, not a host CPU or per-vCPU breakdown. Assigned memory is shown in MiB; positive dynamic-memory demand and demand/assigned ratio are Hyper-V estimates, not guest RAM utilization. Static-memory/nonrunning guests do not receive a fabricated live demand ratio. Localized MemoryStatus is retained in details without English-text inference. Host CPU is the formatted hypervisor logical-processor `_Total` total-run counter where available; root-partition processor usage is never substituted for whole-hypervisor activity. Available memory and committed-byte percentage are explicitly root-partition context, not guest memory. Provider gauge/cooked-counter intervals differ from the display refresh and are not an atomic snapshot.

**Storage is host-volume context across all workloads, not per-VM I/O.** Map up to 16 current attached leaf VHD paths to at most eight drive-letter volumes using `Get-Volume -FilePath`, and recheck unique volume identity before attributing a raw logical-disk instance. Rebuild mappings each sample; do not map CSV/mount-point/SMB/pass-through storage to an assumed C: drive, infer orphan disks, or walk differencing parents. Other VMs/apps contribute to these volume counters. Details retain leaf paths, volume IDs, raw current/previous values and actual intervals. Only six volume rows are shown at once; additional volumes remain in details/export.

Validate raw counter metadata before computing units: byte rate counters use performance-clock deltas; read/write latency uses AverageTimer32 numerator deltas divided by performance frequency and completed-operation base deltas, converted to milliseconds. Queue length is an instantaneous reported count. A first sample is warming up; zero completed I/O makes latency undefined/idle, not zero; nonadvancing clocks, frequency changes, reset/wrapped/malformed counters or unsupported definitions are unavailable. Baselines for absent/remapped volumes are discarded. Unknown sources and failures remain coverage gaps; missing dependencies/counters are never installed/repaired. No resource metering is enabled/reset, and no VM, service or network state is changed. High CPU, queue or utilization alone does not establish a bottleneck or a hung guest.

The report contains the retained samples with their individual source coverage, a total-captured count, and latest-source coverage at the report level. JSON preserves the window/coverage; CSV contains retained sample rows using existing spreadsheet protection and overwrite refusal. VM state is checked again after each capture; disappearance/migration stops the session without substituting another host. State changes during capture are marked partial. Native source availability and live behavior require validation on a Hyper-V host; automated tests use synthetic counter values and mocked APIs.

Microsoft references: [Timer algorithm counter types](https://learn.microsoft.com/en-us/windows/win32/wmisdk/timer-algorithm-counter-types), [PerformanceCounterType.AverageTimer32](https://learn.microsoft.com/en-us/dotnet/api/system.diagnostics.performancecountertype), and [WMI performance counter types](https://learn.microsoft.com/en-us/windows/win32/wmisdk/wmi-performance-counter-types).

## OneDrive troubleshooting (21)

Read-only current-user OneDrive/SharePoint sync status, provider messages and quota, user/session/client context and local free space. Includes a five-second target monitor with view-only pause, transitions, observed durations and bounded history; use the existing file-lock finder for a specifically suspected file. Requires x64 Windows and PowerShell 5.1/7. Live status additionally requires the supported Windows/provider API and the affected interactive user session. See [OneDrive troubleshooting: helper verification, compatibility, coverage and tests](ONEDRIVE-TROUBLESHOOTING.md).

## ETW Live Explorer (22)

Standalone provider/schema explorer, read-only active-session inventory and explicitly confirmed process/file tracing proof of concept. Uses a CI-built, SHA-256-verified native ETW/TDH helper on x64 Windows with PowerShell 5.1/7; only live kernel captures require elevation. Reuses filtering, details, coverage and local JSON/CSV exports, with bounded histories and an independent owned-session cleanup guardian. Registry/DNS presets remain deferred. See [ETW scope, privacy, correlation limits, cleanup and validation](ETW-LIVE-EXPLORER.md).
