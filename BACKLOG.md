# Toolkit backlog

## Session 2 — Toolkit candidates

Session 2 candidates are implemented in Windows Toolkit 0.34.0 and Linux Toolkit 0.8.0. SQL inspectors follow the existing copy-only snippet workflow. Priorities are retained for reference.

| Toolkit | Candidate | Priority | Status |
| --- | --- | --- | --- |
| Windows | SQL Server oldest active transaction inspector | High | Implemented |
| Windows | SQL Server session input buffer inspector | High | Implemented |
| Windows | SQL Server transaction log reuse diagnostics | High | Implemented |
| Windows | RPC endpoint and connectivity diagnostics | Medium | Implemented |
| Linux | Deleted but open file inspector | High | Implemented |
| Linux | Filesystem usage discrepancy diagnostics | Medium | Implemented |

### Windows: SQL Server oldest active transaction inspector

Show the oldest active transactions with age, database, session, login, host, application, request state and available SQL context. Include idle sessions with open transactions and explain missing visibility or permissions.

Existing related coverage: [long-running transactions](sql-query/sql/connections/long-running-transactions.sql) already lists user transactions older than a threshold. The oldest inspector adds database-specific internal/sessionless transaction and log-allocation context. The [SQL Server snippets](sql-query/sql/README.md) are copy-only; a connected inspector would require a separate implementation decision. Keep inspection read-only; do not kill sessions or roll back transactions.

### Windows: SQL Server session input buffer inspector

Inspect a selected session's last submitted command alongside session and current-request context. Distinguish the input buffer from currently executing SQL and explain unavailable or restricted results.

Existing related coverage: existing transaction and blocking snippets use `sys.dm_exec_input_buffer`; the dedicated inspector is now available in Connections & Sessions as a copy-only query.

### Windows: SQL Server transaction log reuse diagnostics

Combine database recovery model, log usage and `log_reuse_wait_desc` with relevant evidence for waits such as active transactions, log backups and availability replicas. Explain what is observed and what still needs checking. Keep the tool diagnostic; no automatic shrink, recovery-model change or backup operation.

Existing related coverage: [recovery models](sql-query/sql/health/recovery-models.sql) already reports the recovery model and current reuse wait. The new diagnostics add log usage, transaction, VLF, backup and replica evidence.

### Windows: RPC endpoint and connectivity diagnostics

Check a selected host's endpoint mapper and, where enumeration is supported, the advertised RPC endpoints and their connectivity. Report DNS, TCP connectivity, endpoint enumeration and authorization failures separately. A reachable TCP 135 does not establish that the advertised service endpoints are reachable. Do not change firewall rules or services.

### Linux: Deleted but open file inspector

List unlinked files still held open by processes, with process identity, descriptor, filesystem and available size/allocation information. Uses a bounded `/proc` descriptor scan with Python 3, showing permission and namespace limitations. Deduplicate files held by multiple descriptors or processes when estimating retained space; do not treat logical size as reclaimable allocation. Do not close descriptors or restart processes automatically.

### Linux: Filesystem usage discrepancy diagnostics

Investigate why `df` and `du` disagree on a selected filesystem. Correlate filesystem capacity and inode usage with a bounded directory scan, deleted-open files, mount boundaries and available filesystem-specific evidence. Explain permissions, namespaces, snapshots, reserved space and accounting differences without assuming every discrepancy is a leak. Make potentially expensive scans explicit and do not delete files or alter mounts.

Existing related coverage: `lin/modules/Storage.sh` already reports filesystem and inode usage; Synology diagnostics include an optional folder-size scan. The new diagnostics reuse the deleted-open inspector.
