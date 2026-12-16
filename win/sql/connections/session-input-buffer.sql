-- Last submitted command for one session, even when it has no active request.
-- Input buffers may contain sensitive SQL/literals. This query does not execute the command.
-- Requires VIEW SERVER STATE; SQL Server 2022+: VIEW SERVER PERFORMANCE STATE.
DECLARE @SessionId smallint = {{SessionId}};
IF NOT EXISTS (SELECT 1 FROM sys.dm_exec_sessions WHERE session_id = @SessionId)
BEGIN
    SELECT N'Session absent or not visible to this login; it may have disconnected.' AS Observation;
    RETURN;
END;
SELECT s.session_id AS SessionId, s.login_name AS LoginName,
       s.host_name AS HostName, s.program_name AS ProgramName,
       s.status AS SessionStatus, s.open_transaction_count AS OpenTransactionCount,
       s.last_request_start_time AS LastRequestStart, s.last_request_end_time AS LastRequestEnd,
       r.request_id AS RequestId, r.status AS RequestStatus, r.command AS RequestCommand,
       r.wait_type AS WaitType, r.blocking_session_id AS BlockingSessionId,
       ib.event_type AS InputEventType, ib.event_info AS LastSubmittedCommand,
       CASE WHEN r.sql_handle IS NOT NULL THEN
         SUBSTRING(txt.text, (r.statement_start_offset / 2) + 1,
           ((CASE WHEN r.statement_end_offset = -1 THEN DATALENGTH(txt.text)
                   ELSE r.statement_end_offset END - r.statement_start_offset) / 2) + 1)
       END AS CurrentStatement
FROM sys.dm_exec_sessions AS s
LEFT JOIN sys.dm_exec_requests AS r ON r.session_id = s.session_id
OUTER APPLY sys.dm_exec_input_buffer(s.session_id, NULL) AS ib
OUTER APPLY sys.dm_exec_sql_text(r.sql_handle) AS txt
WHERE s.session_id = @SessionId;
-- Session IDs can be reused; correlate login, host, application and observation time.
GO
