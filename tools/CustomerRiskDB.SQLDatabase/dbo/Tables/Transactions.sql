CREATE TABLE [dbo].[Transactions] (
    [TransactionId]    BIGINT          IDENTITY (1, 1) NOT NULL,
    [CustomerId]       INT             NOT NULL,
    [TransactionType]  NVARCHAR (30)   NOT NULL,
    [Amount]           DECIMAL (18, 2) NOT NULL,
    [Currency]         CHAR (3)        DEFAULT ('USD') NOT NULL,
    [MerchantName]     NVARCHAR (200)  NULL,
    [MerchantCategory] NVARCHAR (100)  NULL,
    [TransactionDate]  DATETIME2 (7)   DEFAULT (sysutcdatetime()) NOT NULL,
    [Location]         NVARCHAR (100)  NULL,
    [Channel]          NVARCHAR (20)   DEFAULT ('Online') NOT NULL,
    [IsInternational]  BIT             DEFAULT ((0)) NOT NULL,
    [Status]           NVARCHAR (20)   DEFAULT ('Completed') NOT NULL,
    PRIMARY KEY CLUSTERED ([TransactionId] ASC),
    FOREIGN KEY ([CustomerId]) REFERENCES [dbo].[Customers] ([CustomerId])
);


GO

CREATE NONCLUSTERED INDEX [IX_Transactions_CustomerId]
    ON [dbo].[Transactions]([CustomerId] ASC);


GO

CREATE NONCLUSTERED INDEX [IX_Transactions_Date]
    ON [dbo].[Transactions]([TransactionDate] ASC);


GO

CREATE NONCLUSTERED INDEX [IX_Transactions_MerchantCategory]
    ON [dbo].[Transactions]([MerchantCategory] ASC);


GO

