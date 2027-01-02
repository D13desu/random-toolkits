# Random Toolkits

The [tools.d0xd.com homepage](https://tools.d0xd.com/) includes local file investigation, formatting, comparison, encoding, hashing and network utilities. They process data locally without uploads, third-party scripts or input persistence. Existing `/win`, `/lin`, `/m365`, `/s1` and `/dfir-win` script endpoints remain available. See [browser tools maintenance](browser/README.md).

The [local text editor](https://tools.d0xd.com/editor/) adds tabs, syntax highlighting, regex find/replace and local file open/save. Draft recovery is opt-in. See [editor help and build instructions](editor/README.md).

The [XML formatter and tree viewer](https://tools.d0xd.com/inspect/#xml) preserves mixed content and explores node paths. The [file inspector](https://tools.d0xd.com/inspect/#file) uses a self-hosted libmagic database to identify formats and reads Windows PE headers, imports, resources and embedded certificate metadata locally. See [help and limits](inspect/README.md).

The [local investigation tools](https://tools.d0xd.com/forensics/#har) add HAR network analysis, Windows LNK metadata inspection and binary strings/carving. See [help and limits](forensics/README.md).

The [SQLite viewer](https://tools.d0xd.com/sqlite/) browses tables and views, runs read-only SQL, exports results and inspects BLOBs locally, with optional committed WAL snapshot recovery. See [help and limits](sqlite/README.md).

The [browser file transfer](https://tools.d0xd.com/transfer/) is homepage slot 1 and sends files to a chosen peer over encrypted WebRTC, with automatic single-link pairing and receiver approval. Choose/drop files to generate a link, then copy it; offers are automatic once connected. Optional identity comparison and connection settings are under Advanced; live payload speed and current-file ETA appear during transfers. A small VPS signalling service exchanges temporary connection metadata; advanced manual codes remain available. Single files and batches of up to 1,000 files require receiver approval and stream sequentially. Public STUN starts enabled; optional session-only coturn settings can relay encrypted traffic. Supported desktop Chrome/Edge receivers write to a selected destination (a new subfolder for batches); modern Firefox receives large files into browser temporary storage and then downloads the result. Quota, filesystem and practical resources apply; unsupported storage contexts retain a 100 MiB memory fallback. The [VPS deployment package](transfer/signalling/README.md) includes the Node.js service, systemd/Caddy templates and commands. No file-upload server. See [network requirements and limits](transfer/README.md).

Personal system administration, investigation, and troubleshooting tools.

Maintainers: see [Architecture and maintenance](ARCHITECTURE.md) for the source-of-truth map, extension recipes, build process, and GitHub Actions walkthrough.

Planned toolkit candidates and priorities are tracked in the [toolkit backlog](BACKLOG.md).

## Toolkits

| Toolkit | Purpose | Requirements |
| --- | --- | --- |
| [Windows Toolkit](win/README.md) | Windows diagnostics, inventory, troubleshooting, and confirmed repairs | Windows PowerShell 5.0+; 5.1 or 7 recommended |
| [M365 Toolkit](m365/README.md) | Read-only Microsoft 365 investigation and reporting | PowerShell 7.4+ and the relevant Microsoft 365 permissions |
| [SentinelOne Toolkit](s1/README.md) | Endpoint inventory, health, threats/isolation and multi-device event search via scoped APIs | PowerShell 7.4+ and a scoped console API token |
| [Windows DFIR](dfir-win/README.md) | IIS / ASP.NET triage, logon/RDP and PowerShell history, persistence and local evidence bundles | Windows PowerShell 5.1+; 64-bit shell on 64-bit Windows |
| [Linux Toolkit](lin/README.md) | Linux diagnostics, inventory, and explicitly confirmed maintenance | Bash 4+ and standard distribution utilities |

## Windows Toolkit

```powershell
irm https://tools.d0xd.com/win | iex
```

See the [Windows menu catalog](win/README.md) for the available tools and changes.

## M365 Toolkit

```powershell
irm https://tools.d0xd.com/m365/ | iex
```

The M365 launcher verifies the downloaded toolkit before running it. Review remote scripts before execution.

## Linux Toolkit

```bash
curl -fsSL https://tools.d0xd.com/lin/ | bash
```

See the [Linux toolkit guide](lin/README.md) for the safer download-and-review workflow, available checks, and maintenance safeguards.

## Windows DFIR

```powershell
irm https://tools.d0xd.com/dfir-win/ | iex
```

See the [Windows DFIR guide](dfir-win/README.md) for collection limits, interpretation and local report export.

## SQL Server query builder

The [SQL Server browser builder](sql-query/README.md) provides the former Windows CLI library of 35 T-SQL templates, with category selection, validated parameters, live preview and copy controls. It displays permissions, compatibility, cost and modification warnings, and never connects to or executes against SQL Server. SQL and SentinelOne query builders occupy homepage slots 9 and 10, following the prioritized file-transfer tool.

## SentinelOne PowerQuery builder

Use the [browser query builder](s1-query/README.md) to prepare reusable SentinelOne searches with custom parameters, optional device filters and a live preview. Queries are built locally and copied into SentinelOne; no credentials or API calls are needed. The CLI below retains live Event Search and JSON/CSV exports.

## SentinelOne Toolkit

```powershell
pwsh -NoExit -Command "irm https://tools.d0xd.com/s1/ | iex"
```

The launcher verifies the downloaded code before the masked API-token prompt. See [SentinelOne scope, authentication and limits](s1/README.md).
