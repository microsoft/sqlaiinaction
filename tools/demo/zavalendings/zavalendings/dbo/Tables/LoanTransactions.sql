CREATE TABLE [dbo].[LoanTransactions] (
    [TransactionId]      BIGINT          IDENTITY (1, 1) NOT NULL,
    [LoanId]             BIGINT          NOT NULL,
    [TransactionDate]    DATE            NOT NULL,
    [TransactionType]    NVARCHAR (20)   NOT NULL,
    [Amount]             DECIMAL (18, 2) NOT NULL,
    [RunningBalance]     DECIMAL (18, 2) NOT NULL,
    [InterestComponent]  DECIMAL (18, 2) NULL,
    [PrincipalComponent] DECIMAL (18, 2) NULL,
    [DaysPastDue]        INT             DEFAULT ((0)) NOT NULL,
    [LoanType]           NVARCHAR (30)   NOT NULL,
    [Region]             NVARCHAR (50)   NOT NULL,
    [Channel]            NVARCHAR (20)   NOT NULL,
    [CreditScoreBand]    NVARCHAR (20)   NOT NULL,
    [ProcessedBy]        NVARCHAR (50)   DEFAULT ('AutoPay') NOT NULL,
    [CreatedAt]          DATETIME2 (7)   DEFAULT (sysutcdatetime()) NOT NULL
);


GO

CREATE NONCLUSTERED INDEX [IX_LoanTransactions_LoanId]
    ON [dbo].[LoanTransactions]([LoanId] ASC, [TransactionDate] DESC)
    INCLUDE([TransactionType], [Amount], [RunningBalance], [Region], [Channel]);


GO

CREATE CLUSTERED COLUMNSTORE INDEX [CCI_LoanTransactions]
    ON [dbo].[LoanTransactions] ORDER([TransactionDate]);


GO

