# Toolkit backlog

## Session 2 — Toolkit candidates

These are planned candidates, not implemented features. Priorities reflect the requested order of importance; this list does not schedule releases.

| Toolkit | Candidate | Priority | Status |
| --- | --- | --- | --- |
| Windows | SQL Server oldest active transaction inspector | High | Planned |
| Windows | SQL Server session input buffer inspector | High | Planned |
| Windows | SQL Server transaction log reuse diagnostics | High | Planned |
| Windows | RPC endpoint and connectivity diagnostics | Medium | Planned |
| Linux | Deleted but open file inspector | High | Planned |
| Linux | Filesystem usage discrepancy diagnostics | Medium | Planned |

### Windows: SQL Server oldest active transaction inspector

Show the oldest active transactions with age, database, session, login, host, application, request state and available SQL context. Include idle sessions with open transactions and explain missing visibility or permissions.

Starting point: [long-running transactions](win/sql/connections/long-running-transactions.sql) already lists user transactions older than a threshold. Extend or reuse it rather than add a duplicate query. The current [SQL Server snippets](win/sql/README.md) are copy-only; a connected inspector would require a separate implementation decision. Keep inspection read-only; do not kill sessions or roll back transactions.

### Windows: SQL Server session input buffer inspector

Inspect a selected session's last submitted command alongside session and current-request context. Distinguish the input buffer from currently executing SQL and explain unavailable or restricted results.

Starting point: existing transaction and blocking snippets use `sys.dm_exec_input_buffer`; there is no dedicated session input buffer inspector. Follow the same copy-only versus connected-tool decision as the transaction inspector.

### Windows: SQL Server transaction log reuse diagnostics

Combine database recovery model, log usage and `log_reuse_wait_desc` with relevant evidence for waits such as active transactions, log backups and availability replicas. Explain what is observed and what still needs checking. Keep the tool diagnostic; no automatic shrink, recovery-model change or backup operation.

Starting point: [recovery models](win/sql/health/recovery-models.sql) already reports the recovery model and current reuse wait. Expand that evidence rather than present the wait label alone as a diagnosis.

### Windows: RPC endpoint and connectivity diagnostics

Check a selected host's endpoint mapper and, where enumeration is supported, the advertised RPC endpoints and their connectivity. Report DNS, TCP connectivity, endpoint enumeration and authorization failures separately. A reachable TCP 135 does not establish that the advertised service endpoints are reachable. Do not change firewall rules or services.

### Linux: Deleted but open file inspector

List unlinked files still held open by processes, with process identity, descriptor, filesystem and available size/allocation information. Consider `lsof +L1` and a `/proc` fallback, showing permission and namespace limitations. Deduplicate files held by multiple descriptors or processes when estimating retained space; do not treat logical size as reclaimable allocation. Do not close descriptors or restart processes automatically.

### Linux: Filesystem usage discrepancy diagnostics

Investigate why `df` and `du` disagree on a selected filesystem. Correlate filesystem capacity and inode usage with a bounded directory scan, deleted-open files, mount boundaries and available filesystem-specific evidence. Explain permissions, namespaces, snapshots, reserved space and accounting differences without assuming every discrepancy is a leak. Make potentially expensive scans explicit and do not delete files or alter mounts.

Starting point: `lin/modules/Storage.sh` already reports filesystem and inode usage; Synology diagnostics include an optional folder-size scan. Reuse shared storage evidence and the planned deleted-open inspector.
