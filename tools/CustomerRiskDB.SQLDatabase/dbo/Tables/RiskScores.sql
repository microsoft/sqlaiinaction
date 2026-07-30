CREATE TABLE [dbo].[RiskScores] (
    [RiskScoreId]   INT            IDENTITY (1, 1) NOT NULL,
    [CustomerId]    INT            NOT NULL,
    [TransactionId] BIGINT         NULL,
    [RiskScore]     DECIMAL (5, 2) NOT NULL,
    [RiskCategory]  NVARCHAR (20)  NOT NULL,
    [RiskFactors]   NVARCHAR (MAX) NULL,
    [ScoredAt]      DATETIME2 (7)  DEFAULT (sysutcdatetime()) NOT NULL,
    [ModelVersion]  NVARCHAR (20)  DEFAULT ('v2.1') NOT NULL,
    [ReviewStatus]  NVARCHAR (20)  DEFAULT ('Pending') NOT NULL,
    PRIMARY KEY CLUSTERED ([RiskScoreId] ASC),
    FOREIGN KEY ([CustomerId]) REFERENCES [dbo].[Customers] ([CustomerId]),
    FOREIGN KEY ([TransactionId]) REFERENCES [dbo].[Transactions] ([TransactionId])
);


GO

CREATE NONCLUSTERED INDEX [IX_RiskScores_CustomerId]
    ON [dbo].[RiskScores]([CustomerId] ASC);


GO

CREATE NONCLUSTERED INDEX [IX_RiskScores_RiskCategory]
    ON [dbo].[RiskScores]([RiskCategory] ASC);


GO

CREATE NONCLUSTERED INDEX [IX_RiskScores_ScoredAt]
    ON [dbo].[RiskScores]([ScoredAt] ASC);


GO

CREATE NONCLUSTERED INDEX [IX_RiskScores_TransactionId]
    ON [dbo].[RiskScores]([TransactionId] ASC);


GO

