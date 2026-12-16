-- Oldest transactions with work in the selected database, including idle sessions.
-- Shared/distributed transactions can have several sessions. Internal transactions may have none.
-- Requires VIEW SERVER STATE; SQL Server 2022+: VIEW SERVER PERFORMANCE STATE.
USE {{Database}};
GO
SELECT TOP ({{TopCount}})
       at.transaction_id AS TransactionId, at.name AS TransactionName,
       at.transaction_begin_time AS BeginTime,
       DATEDIFF_BIG(SECOND, at.transaction_begin_time, GETDATE()) AS AgeSeconds,
       at.transaction_type AS TransactionType, at.transaction_state AS TransactionState,
       DB_NAME(dt.database_id) AS DatabaseName,
       dt.database_transaction_log_bytes_used AS LogBytesUsed,
       dt.database_transaction_log_bytes_reserved AS LogBytesReserved,
       st.session_id AS SessionId, s.login_name AS LoginName,
       s.host_name AS HostName, s.program_name AS ProgramName,
       s.status AS SessionStatus, s.open_transaction_count AS OpenTransactionCount,
       r.status AS RequestStatus, r.command AS CurrentRequestCommand,
       r.wait_type AS WaitType, r.blocking_session_id AS BlockingSessionId,
       CASE WHEN st.session_id IS NOT NULL THEN ib.event_info END AS LastSubmittedCommand
FROM sys.dm_tran_active_transactions AS at
JOIN sys.dm_tran_database_transactions AS dt ON dt.transaction_id = at.transaction_id
LEFT JOIN sys.dm_tran_session_transactions AS st ON st.transaction_id = at.transaction_id
LEFT JOIN sys.dm_exec_sessions AS s ON s.session_id = st.session_id
LEFT JOIN sys.dm_exec_requests AS r ON r.session_id = st.session_id
OUTER APPLY sys.dm_exec_input_buffer(COALESCE(st.session_id, @@SPID), NULL) AS ib
WHERE dt.database_id = DB_ID()
ORDER BY at.transaction_begin_time, at.transaction_id, st.session_id, r.request_id;
-- LastSubmittedCommand is the input buffer, not proof of currently executing SQL.
-- TOP limits result rows (a shared transaction can occupy several rows).
GO
