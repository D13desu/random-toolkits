# Windows Toolkit changelog

## 0.35.0

- Add Active Directory Replication Health under Network → Active Directory and time, with quick/detailed replication, queues/topology, DNS, time, selected DC-to-DC RPC and consolidated report options.
- Preserve structured failure codes, last-success timestamps, FSMO/controller inventory, pending operations, Directory Service events, localized native output and explicit PASS/WARNING/FAIL/UNKNOWN coverage.
- Reuse shared menus, RPC endpoint enumeration and non-overwriting JSON/CSV exports. Verify the source DC before remote TCP tests; no local substitution, dynamic port scan, forced replication or configuration change.
- Limit DCDiag DNS to read-only basic/record-registration tests rather than its default dynamic-update-inclusive suite. Add bounded worker, safety, partial-result and export tests.

Earlier releases predate this Windows-specific changelog; `win/VERSION` remains authoritative.
