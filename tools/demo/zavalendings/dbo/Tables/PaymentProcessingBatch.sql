CREATE TABLE [dbo].[PaymentProcessingBatch] (
    [BatchRowId]       BIGINT          IDENTITY (1, 1) NOT NULL,
    [LoanId]           BIGINT          NOT NULL,
    [ProcessedDate]    DATETIME2 (7)   DEFAULT (sysutcdatetime()) NOT NULL,
    [TransactionType]  NVARCHAR (20)   NOT NULL,
    [BatchAmount]      DECIMAL (18, 2) NOT NULL,
    [PrincipalApplied] DECIMAL (18, 2) NOT NULL,
    [InterestApplied]  DECIMAL (18, 2) NOT NULL,
    [FeesApplied]      DECIMAL (18, 2) NOT NULL,
    [NewBalance]       DECIMAL (18, 2) NOT NULL,
    [ProcessingStatus] NVARCHAR (20)   DEFAULT (N'Processed') NOT NULL,
    [AuditTrail]       NVARCHAR (800)  NOT NULL
);


GO

CREATE CLUSTERED INDEX [CIX_PaymentProcessingBatch_LoanId]
    ON [dbo].[PaymentProcessingBatch]([LoanId] ASC);


GO

