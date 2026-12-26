# Windows Toolkit changelog

## 0.36.0

- Add read-only Browser inspection under Windows Security (11): current-account Chrome/Edge extension files and metadata, homepage/startup/search preferences, notification exceptions, Firefox profiles/preferences/add-ons, browser policies and current/public Desktop/Start Menu shortcuts.
- Preserve source paths, read timestamps, incomplete coverage and review explanations; reuse filterable menus, full details and non-overwriting JSON/CSV exports. No browsers/extensions are launched, settings changed or dependencies installed.
- Bound file reads, profile/extension counts, shortcut traversal and collection duration; skip network/out-of-scope/reparse-point paths. Explicitly report unsupported Firefox notification/search databases, installation policies and custom browser roots instead of a clean verdict.

## 0.35.2

- Fix menu pagination to reserve header, description and command rows before calculating visible entries, including after terminal resizing.
- Compact Recent changes timeline entries to two lines: UTC/category/action and subject/change. Full source identifiers, messages and XML remain available on selection and in exports.

## 0.35.1

- Move the copy-only SQL Server query library to `/sql-query/` in Browser Workbench; remove its embedded code and main-menu entry from the Windows launcher.
- Renumber File and content search, File lock finder and Recent changes timeline to 17, 18 and 19; their diagnostic behavior is unchanged.

## 0.35.0

- Add Active Directory Replication Health under Network → Active Directory and time, with quick/detailed replication, queues/topology, DNS, time, selected DC-to-DC RPC and consolidated report options.
- Preserve structured failure codes, last-success timestamps, FSMO/controller inventory, pending operations, Directory Service events, localized native output and explicit PASS/WARNING/FAIL/UNKNOWN coverage.
- Reuse shared menus, RPC endpoint enumeration and non-overwriting JSON/CSV exports. Verify the source DC before remote TCP tests; no local substitution, dynamic port scan, forced replication or configuration change.
- Limit DCDiag DNS to read-only basic/record-registration tests rather than its default dynamic-update-inclusive suite. Add bounded worker, safety, partial-result and export tests.

Earlier releases predate this Windows-specific changelog; `win/VERSION` remains authoritative.
