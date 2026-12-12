# Windows DFIR Toolkit 0.1.0

Local live triage for Windows PowerShell 5.1+ and PowerShell 7 on Windows. Use a 64-bit shell on 64-bit Windows, preferably elevated. No modules or binaries are downloaded, no settings changed, and no data uploaded. Reading a live system still changes volatile state; this is not a forensic acquisition tool.

```powershell
irm https://tools.d0xd.com/dfir-win/ | iex
```

For review before execution, download `DFIR-Toolkit.ps1`, inspect it, and execute the local file. The endpoint is the same self-contained script. Arrow keys / Enter select entries; Esc, Backspace, Q, B or 0 return. Ctrl+C quits. Standard terminal input is supported when direct key input is unavailable.

## First release

- Vulnerability / campaign triage: NemesIIS / IIS and ASP.NET.
- Current host and persistence snapshot: OS, hotfixes, System.Web versions, processes, services, tasks, local users, selected Run keys and TCP connections.
- Review the last triage report, inspect individual leads, source coverage, patch context and host inventory.
- Explicit export to a chosen local directory: JSON report, interpretation notes, SHA256 manifest, ZIP and ZIP hash sidecar. No raw log files, file contents or full configuration are collected.

Exported request text, event XML, task arguments and paths can contain sensitive data. Select an appropriately protected local folder. Hashes detect later changes; they do not prove authenticity. Partial exports are retained and their path is reported if export fails.

## NemesIIS workflow

Choose a lookback of 1–30 days (default 7). The module discovers local IIS log/web roots from applicationHost.config, and accepts an additional local IIS log directory. It does not retain the configuration contents or web.config. UNC roots and reparse points are excluded. Exported coverage records each discovery/query failure.

1. Inventory the host and IIS service. An absent service means **not detected**, not proof IIS was never installed. IIS Express is outside this module's assessment.
2. Compare the OS build and revision with the published Microsoft CVE-2026-105519 fixed-build mapping. Server 2025 and Windows 11 share build 26100 but have different thresholds. Unknown branches stay unknown. This is a build comparison: verify actual updates, restart state and the vendor's current guidance.
3. For .NET CVE-2026-142748, show installed System.Web file/product versions and hotfixes for manual verification. No automatic patched/unpatched verdict: a validated mapping for all OS / .NET servicing branches is not yet implemented.
4. Read recent W3C `.log` files and flag the NemesIIS name in user agents, encoded traversal and command/script request text. These are **heuristics**, not verified exploit signatures. A 200 response is not proof of exploitation; a 404 is not proof it failed. Client text is untrusted. No IP reputation lists or third-party campaign indicators are embedded.
5. List metadata for recently modified ASP/ASPX/ASHX/ASMX, config, DLL, PS1 and EXE files in discovered web roots. This includes legitimate deployments; timestamps can be manipulated. No file content is read by this check.
6. Review Security 4688 and Sysmon 1 for children of w3wp.exe. Include Defender 1116/1117, service installation 7045 and task registration/update 106/140 as context. Not all these events indicate malicious activity.

Patched does not mean never compromised. No leads does not establish a clean system. Inspect coverage, selected time window, retention and logging settings before drawing conclusions. Process audit fields, command-line logging, Defender and Sysmon may be absent. Current inventories are not historical baselines. HTTPERR/FREB, script-block logs, memory, full persistence coverage, custom providers, offline images and deleted data are outside this first version.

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

Source collectors live in `modules/Triage.ps1`. `tests/Sync-DFIR.ps1` embeds them, the rule set and the shared Windows menu engine into `DFIR-Toolkit.ps1`, then copies the endpoint to `index.html`. Run `tests/Test-DFIR.ps1` for synthetic/mocked parser, cap, patch-boundary, coverage and bundle-integrity tests. No live client logs or source script are executed by these tests.
