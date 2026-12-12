# Windows DFIR Toolkit 0.2.0

Local live triage for Windows PowerShell 5.1+ and PowerShell 7 on Windows. Use a 64-bit shell on 64-bit Windows, preferably elevated. No modules or binaries are downloaded, no settings changed, and no data uploaded. Reading a live system still changes volatile state; this is not a forensic acquisition tool.

```powershell
irm https://tools.d0xd.com/dfir-win/ | iex
```

For review before execution, download `DFIR-Toolkit.ps1`, inspect it, and execute the local file. The endpoint is the same self-contained script. Arrow keys / Enter select entries; Esc, Backspace, Q, B or 0 return. Ctrl+C quits. Standard terminal input is supported when direct key input is unavailable.

## Available views

- Vulnerability / campaign triage: NemesIIS / IIS and ASP.NET.
- Current host and persistence snapshot: OS, hotfixes, System.Web versions, processes, services, tasks, local users, selected Run keys and TCP connections.
- Logon/RDP history, PowerShell activity, and expanded persistence inventory.
- Optional time-filtered raw EVTX export of selected channels.
- Review the last collection report, inspect individual leads, source coverage, patch context and host inventory.
- Explicit export to a chosen local directory: JSON report, interpretation notes, SHA256 manifest, ZIP and ZIP hash sidecar. Raw EVTX is collected only through the separate explicit export action. Other file contents and full configuration are excluded.

Exported request text, event XML, task arguments and paths can contain sensitive data. Select an appropriately protected local folder. Hashes detect later changes; they do not prove authenticity. Partial exports are retained and their path is reported if export fails.

## NemesIIS workflow

Choose a lookback of 1–30 days (default 7). The module discovers local IIS log/web roots from applicationHost.config, and accepts an additional local IIS log directory. It does not retain the configuration contents or web.config. UNC roots and reparse points are excluded. Exported coverage records each discovery/query failure.

1. Inventory the host and IIS service. An absent service means **not detected**, not proof IIS was never installed. IIS Express is outside this module's assessment.
2. Compare the OS build and revision with the published Microsoft CVE-2026-105519 fixed-build mapping. Server 2025 and Windows 11 share build 26100 but have different thresholds. Unknown branches stay unknown. This is a build comparison: verify actual updates, restart state and the vendor's current guidance.
3. For .NET CVE-2026-142748, show installed System.Web file/product versions and hotfixes for manual verification. No automatic patched/unpatched verdict: a validated mapping for all OS / .NET servicing branches is not yet implemented.
4. Read recent W3C `.log` files and flag the NemesIIS name in user agents, encoded traversal and command/script request text. These are **heuristics**, not verified exploit signatures. A 200 response is not proof of exploitation; a 404 is not proof it failed. Client text is untrusted. No IP reputation lists or third-party campaign indicators are embedded.
5. List metadata for recently modified ASP/ASPX/ASHX/ASMX, config, DLL, PS1 and EXE files in discovered web roots. This includes legitimate deployments; timestamps can be manipulated. No file content is read by this check.
6. Review Security 4688 and Sysmon 1 for children of w3wp.exe. Include Defender 1116/1117, service installation 7045 and task registration/update 106/140 as context. Not all these events indicate malicious activity.

Patched does not mean never compromised. No leads does not establish a clean system. Inspect coverage, selected time window, retention and logging settings before drawing conclusions. Process audit fields, command-line logging, Defender and Sysmon may be absent. Current inventories are not historical baselines. HTTPERR/FREB, memory, complete persistence coverage, custom providers, offline images and deleted data are outside this module. PowerShell script-block logs have a separate activity view.

## Logon and PowerShell activity

Each view asks for 1–30 days (default 7) and queries a fixed UTC window. Filterable arrow menus show records newest first; details retain named event fields, computer, channel, record ID and original XML. `C` shows coverage, `P` interpretation, and `E` exports the JSON report and hashes. The last report remains available until another collection replaces it.

| View | Channels and IDs |
| --- | --- |
| Logon | Security 4624, 4625, 4634, 4647, 4648, 4672, 4776, 4778, 4779 |
| RDP sessions | TerminalServices-LocalSessionManager/Operational 21–25 |
| RDP authentication | TerminalServices-RemoteConnectionManager/Operational 1149 |
| PowerShell | Microsoft-Windows-PowerShell/Operational and PowerShellCore/Operational 4103, 4104 |
| Classic PowerShell | Windows PowerShell 400, 403, 600 |

Logon summaries include account/domain, address, logon type and ID when supplied by the event. An RDP authentication success does not establish a completed desktop session. Privileged and explicit-credential events provide context, not proof of misuse. Correlation is manual; events are not automatically stitched into sessions.

PowerShell preserves module/script text and block identifiers/part numbers. Fragments are not automatically reassembled. Download, encoding and security-interface text produces a **review heuristic**, including legitimate scripts. The collector's own activity may appear. No transcription files are searched, and audit/script logging is never enabled by the toolkit. Expect missing data when logging was disabled or logs were rotated/deleted.

Each activity source is limited to the newest 500 matches and 8 MiB of XML; individual XML records above 1 MiB are rejected. Parsing errors lower coverage, while valid records remain visible. XML external entities and DTDs are prohibited. The oldest retained timestamp and potential retention gap are included. Those checks cannot establish complete historical coverage.

## Expanded persistence

The separate inventory reads Run, RunOnce, Explorer policy Run and Winlogon entries for the current user, up to 64 loaded user hives, and applicable 32/64-bit views. Machine locations also include IFEO Debugger/GlobalFlag, SilentProcessExit MonitorProcess/ReportingMode, and AppInit DLL settings.

WMI collection in `root/subscription` includes event filters, command-line consumers, active-script consumers and filter-to-consumer bindings. References and script/command text are retained as data. Startup folders cover the common folder, current user and up to 64 loaded profiles; entries have file metadata only. Shortcut targets are not resolved.

Limits: 256 values/subkeys per registry location, 2,000 records per WMI class, 1,000 discovered entries per startup root, a shared 15-second startup discovery budget and 10,000 inventory records overall. Per-source failures and caps remain visible. WMI queries request a 10-second operation timeout; OS calls can exceed requested budgets. No offline hives are mounted or persistence modified. Services/tasks remain available in the existing host snapshot.

## Optional raw EVTX export

Choose **Export selected raw event logs**, select a 1–30-day window, then channel numbers separated by commas. Review the exact UTC range and selected channels, confirm, and choose an existing local destination. Channels are allowlisted: activity channels plus System, Application, Task Scheduler, Sysmon and Defender. Disabled channels may still export retained events.

This action uses the built-in `wevtutil epl`, with an XPath time filter and no overwrite. It includes **all event IDs in each selected channel within the window**, rather than just the activity-view matches. No channel settings or logs are changed/cleared. Raw logs can contain credentials, script text and personal data; use a protected destination.

Each channel has a 30-second budget and a 256 MiB size budget checked while writing. Size can briefly exceed the threshold between checks. Failed exports are reported individually; partial EVTX files are removed where possible and any retained partial file is identified. Other successful exports are preserved. `event-export.json` maps filenames to channels, reports failures and retention metadata, and records the exact window. Successful export does not guarantee complete retention or audit coverage.

The SHA256 manifest covers each included EVTX file, export metadata, report and notes. The ZIP gets its own hash sidecar. Ordinary report export never includes raw EVTX automatically.

## Bounds and coverage

- IIS logs: up to 60 seconds for discovery/read, 40 files, 50 MiB per file, 250,000 lines / file, 64 KiB / line. Files selected by last-write time, rows by UTC timestamp. Up to 1,000 flagged requests across the scan.
- Filesystem discovery: up to 20,000 entries per root, no reparse traversal. Recent web files have a separate 30-second discovery budget and at most 1,000 metadata leads.
- Events: newest 500 matching events per source. Oldest retained timestamps, missing/disabled logs, query failures and caps are reported. This does not prove complete coverage even when no retention gap is detected.
- Time budgets are checked between entries/lines; blocked OS reads/queries can exceed them. Host snapshot commands and event queries do not have a hard process timeout.
- In-memory results disappear when the session ends unless explicitly exported. Live logs can change during reading. Unsupported/malformed W3C rows lower reported coverage.

## Rule provenance and maintenance

`rules/nemesiis.json` is versioned independently from the toolkit. Initial rules were derived from the Microsoft CNA records retrieved on 2026-12-12:

- [CVE-2026-142748, Microsoft advisory](https://msrc.microsoft.com/update-guide/vulnerability/CVE-2026-142748) / [CVE record](https://cveawg.mitre.org/api/cve/CVE-2026-142748)
- [CVE-2026-105519, Microsoft advisory](https://msrc.microsoft.com/update-guide/vulnerability/CVE-2026-105519) / [CVE record](https://cveawg.mitre.org/api/cve/CVE-2026-105519)

These references validate the CVE descriptions and build mapping, not campaign attribution. The NemesIIS workflow name comes from the requested campaign investigation. The uploaded Stoik script informed the workflow; its implementation and unverified KB / IOC claims were not copied. There is no runtime advisory fetch; stale rules require review against current vendor guidance.

Source collectors live in `modules/Triage.ps1`, `modules/Activity.ps1`, `modules/Persistence.ps1` and `modules/Evidence.ps1`. `tests/Sync-DFIR.ps1` embeds them, the rule set and the shared Windows menu engine into `DFIR-Toolkit.ps1`, then copies the endpoint to `index.html`. Run `tests/Test-DFIR.ps1` and `tests/Test-DFIRActivity.ps1` for synthetic/mocked parser, limit, patch-boundary, coverage, persistence, native-failure and bundle-integrity tests. No live client logs or source scripts are executed by these tests. A separate Windows CI smoke test (`tests/Test-DFIREvtxNative.ps1`) exports the runner's System channel to a temporary path with spaces, validates the EVTX signature and removes the output; it is not part of the safe local suite.
