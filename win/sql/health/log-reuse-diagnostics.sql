-- A read-only point-in-time investigation; reuse waits can change between result sets.
-- SQL Server 2016 SP2+ (sys.dm_db_log_stats). No shrink, backup or recovery-model change.
-- Requires VIEW SERVER STATE (2022+: VIEW SERVER PERFORMANCE STATE), database access,
-- and VIEW DATABASE STATE (2022+: VIEW DATABASE PERFORMANCE STATE) for log usage.
USE {{Database}};
GO
SELECT SYSDATETIMEOFFSET() AS ObservedAt, d.name AS DatabaseName,
       d.state_desc AS DatabaseState, d.recovery_model_desc AS RecoveryModel,
       d.log_reuse_wait_desc AS LogReuseWait,
       CASE d.log_reuse_wait_desc
         WHEN 'NOTHING' THEN N'No reuse wait reported at this instant; inspect usage and growth separately.'
         WHEN 'LOG_BACKUP' THEN N'Check successful regular log backups, backup failures and chain requirements.'
         WHEN 'ACTIVE_TRANSACTION' THEN N'Inspect oldest transactions, including idle sessions with open transactions.'
         WHEN 'AVAILABILITY_REPLICA' THEN N'Inspect replica health, synchronization, log send and redo queues.'
         WHEN 'REPLICATION' THEN N'Inspect replication/CDC log reader health and undistributed work.'
         WHEN 'ACTIVE_BACKUP_OR_RESTORE' THEN N'Inspect active backup or restore requests and their progress.'
         WHEN 'CHECKPOINT' THEN N'Inspect checkpoint progress and storage latency; do not assume a manual checkpoint fixes the cause.'
         ELSE N'Correlate the documented wait with current requests, storage and SQL Server error logs.'
       END AS InvestigationHint
FROM sys.databases AS d WHERE d.database_id = DB_ID();
SELECT total_log_size_in_bytes AS TotalLogBytes, used_log_space_in_bytes AS UsedLogBytes,
       used_log_space_in_percent AS UsedLogPercent,
       log_space_in_bytes_since_last_backup AS BytesSinceLastLogBackup
FROM sys.dm_db_log_space_usage;
SELECT log_min_lsn, log_end_lsn, total_vlf_count, active_vlf_count,
       total_log_size_mb, active_log_size_mb, log_truncation_holdup_reason,
       log_backup_time, log_since_last_log_backup_mb
FROM sys.dm_db_log_stats(DB_ID());
-- Database-local transaction allocation; shared transactions can have multiple sessions.
SELECT TOP (20) at.transaction_id, at.transaction_begin_time, st.session_id,
       s.login_name, s.host_name, s.program_name, s.status AS SessionStatus,
       dt.database_transaction_log_bytes_used, dt.database_transaction_log_bytes_reserved
FROM sys.dm_tran_database_transactions AS dt
JOIN sys.dm_tran_active_transactions AS at ON at.transaction_id = dt.transaction_id
LEFT JOIN sys.dm_tran_session_transactions AS st ON st.transaction_id = dt.transaction_id
LEFT JOIN sys.dm_exec_sessions AS s ON s.session_id = st.session_id
WHERE dt.database_id = DB_ID()
ORDER BY at.transaction_begin_time, at.transaction_id;
-- Local replica evidence; no rows can mean non-AG, unavailable metadata or no visible replica.
SELECT DB_NAME(database_id) AS DatabaseName, is_local, synchronization_state_desc,
       synchronization_health_desc, log_send_queue_size, redo_queue_size,
       last_sent_time, last_hardened_time, last_redone_time
FROM sys.dm_hadr_database_replica_states WHERE database_id = DB_ID();
-- DMV log_backup_time is engine evidence; msdb history may be pruned or unavailable.
GO
