/*
    AI Gateway Demo — Score app 1 (allowed) and app 2 (blocked)
    Run reset-ai-demo.sql first.
    
    Target: zavafinsqlserver.database.windows.net / zavalending
*/

-- Score application #1 — Clean (gateway allows)
EXEC dbo.usp_ScoreLoanApplication @ApplicationId = 1;
GO

-- Score application #2 — Prompt injection (gateway blocks)
EXEC dbo.usp_ScoreLoanApplication @ApplicationId = 2;
GO

-- AI operations ledger
SELECT
    OperationId,
    ApplicationId,
    OperationType,
    Decision,
    RiskScore,
    ResponseReturnCode AS HttpCode,
    CAST(ProcessingTimeMs AS NVARCHAR) + 'ms' AS Time,
    ledger_start_transaction_id AS LedgerTxnId
FROM dbo.AIOperationsLedger
ORDER BY OperationId;
GO
