CREATE TABLE [dbo].[LoanHistory] (
    [LoanId]            BIGINT          IDENTITY (1, 1) NOT NULL,
    [ApplicantId]       INT             NULL,
    [LoanType]          NVARCHAR (30)   NOT NULL,
    [RequestedAmount]   DECIMAL (18, 2) NOT NULL,
    [ApprovedAmount]    DECIMAL (18, 2) NULL,
    [InterestRate]      DECIMAL (5, 2)  NULL,
    [TermMonths]        INT             NOT NULL,
    [ApplicantIncome]   DECIMAL (18, 2) NOT NULL,
    [CreditScore]       INT             NOT NULL,
    [DebtToIncomeRatio] DECIMAL (5, 2)  NULL,
    [EmploymentYears]   DECIMAL (4, 1)  NULL,
    [LoanPurpose]       NVARCHAR (200)  NULL,
    [LoanOutcome]       NVARCHAR (20)   NOT NULL,
    [DefaultRate]       DECIMAL (5, 4)  NULL,
    [ApplicationDate]   DATETIME2 (7)   DEFAULT (sysutcdatetime()) NOT NULL,
    [DecisionDate]      DATETIME2 (7)   NULL,
    [LoanNarrative]     NVARCHAR (4000) NULL,
    CONSTRAINT [PK_LoanHistory] PRIMARY KEY CLUSTERED ([LoanId] ASC),
    FOREIGN KEY ([ApplicantId]) REFERENCES [dbo].[Applicants] ([ApplicantId])
);


GO

CREATE NONCLUSTERED INDEX [IX_LoanHistory_CreditScore]
    ON [dbo].[LoanHistory]([CreditScore] ASC);


GO

CREATE NONCLUSTERED INDEX [IX_LoanHistory_Outcome]
    ON [dbo].[LoanHistory]([LoanOutcome] ASC);


GO

CREATE NONCLUSTERED INDEX [IX_LoanHistory_LoanType]
    ON [dbo].[LoanHistory]([LoanType] ASC, [ApplicationDate] ASC);


GO

CREATE NONCLUSTERED INDEX [IX_LoanHistory_ApplicationDate]
    ON [dbo].[LoanHistory]([ApplicationDate] DESC);


GO

CREATE NONCLUSTERED INDEX [IX_LoanHistory_ApplicantId]
    ON [dbo].[LoanHistory]([ApplicantId] ASC)
    INCLUDE([ApprovedAmount], [InterestRate]);


GO

CREATE FULLTEXT INDEX ON [dbo].[LoanHistory]
    ([LoanNarrative] LANGUAGE 1033)
    KEY INDEX [PK_LoanHistory]
    ON [FT_ZavaLending];


GO

