CREATE VIEW [dbo].[LoanDecisionAudit_Ledger] AS			SELECT [AuditId], [LoanId], [Decision], [ReasonCode], [RiskScore], [DecisionMaker], [DecisionDate], [ledger_start_transaction_id] AS [ledger_transaction_id], [ledger_start_sequence_number] AS [ledger_sequence_number], 1 AS [ledger_operation_type], N'INSERT' AS [ledger_operation_type_desc] FROM [dbo].[LoanDecisionAudit]

GO

