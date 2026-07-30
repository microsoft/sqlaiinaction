CREATE TABLE [dbo].[LoanDecisionAudit] (
    [AuditId]                      BIGINT                                                  IDENTITY (1, 1) NOT NULL,
    [LoanId]                       BIGINT                                                  NOT NULL,
    [Decision]                     NVARCHAR (20)                                           NOT NULL,
    [ReasonCode]                   NVARCHAR (50)                                           NOT NULL,
    [RiskScore]                    DECIMAL (5, 2)                                          NOT NULL,
    [DecisionMaker]                NVARCHAR (100)                                          NOT NULL,
    [DecisionDate]                 DATETIME2 (7)                                           DEFAULT (sysutcdatetime()) NOT NULL,
    [ledger_start_transaction_id]  BIGINT GENERATED ALWAYS AS TRANSACTION_ID START HIDDEN  NOT NULL,
    [ledger_start_sequence_number] BIGINT GENERATED ALWAYS AS SEQUENCE_NUMBER START HIDDEN NOT NULL
)
WITH (LEDGER = ON (LEDGER_VIEW=[dbo].[LoanDecisionAudit_Ledger] (TRANSACTION_ID_COLUMN_NAME=ledger_transaction_id,SEQUENCE_NUMBER_COLUMN_NAME=ledger_sequence_number,OPERATION_TYPE_COLUMN_NAME=ledger_operation_type,OPERATION_TYPE_DESC_COLUMN_NAME=ledger_operation_type_desc),APPEND_ONLY= ON));


GO

