CREATE TABLE [dbo].[LoanHistoryExpanded] (
    [LoanId]            BIGINT          NOT NULL,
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
    [ApplicationDate]   DATETIME2 (7)   NOT NULL,
    [DecisionDate]      DATETIME2 (7)   NULL,
    [Region]            NVARCHAR (50)   DEFAULT ('US-West') NOT NULL,
    [Channel]           NVARCHAR (20)   DEFAULT ('Web') NOT NULL,
    CONSTRAINT [PK_LoanHistoryExpanded] PRIMARY KEY CLUSTERED ([LoanId] ASC)
);


GO

CREATE NONCLUSTERED INDEX [IX_LoanHistoryExpanded_TypeScore]
    ON [dbo].[LoanHistoryExpanded]([LoanType] ASC, [CreditScore] ASC)
    INCLUDE([DefaultRate], [LoanOutcome], [ApprovedAmount]);


GO

