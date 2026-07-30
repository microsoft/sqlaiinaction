CREATE TABLE [dbo].[DailyLedgerSnapshot] (
    [LoanId]             BIGINT          NOT NULL,
    [TransactionDate]    DATE            NOT NULL,
    [TransactionType]    NVARCHAR (20)   NOT NULL,
    [Amount]             DECIMAL (18, 2) NOT NULL,
    [RunningBalance]     DECIMAL (18, 2) NOT NULL,
    [InterestComponent]  DECIMAL (18, 2) NOT NULL,
    [PrincipalComponent] DECIMAL (18, 2) NOT NULL,
    [DaysPastDue]        INT             NOT NULL,
    [LoanType]           NVARCHAR (20)   NOT NULL,
    [Region]             NVARCHAR (20)   NOT NULL,
    [Channel]            NVARCHAR (20)   NOT NULL,
    [CreditScoreBand]    NVARCHAR (20)   NOT NULL,
    [Source]             NVARCHAR (20)   NOT NULL,
    [ProcessedDate]      DATETIME2 (7)   DEFAULT (sysutcdatetime()) NOT NULL,
    [Notes]              NVARCHAR (500)  DEFAULT (N'') NOT NULL,
    [AuditTrail]         NVARCHAR (500)  DEFAULT (N'') NOT NULL
);


GO

