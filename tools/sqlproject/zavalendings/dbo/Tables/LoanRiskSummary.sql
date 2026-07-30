CREATE TABLE [dbo].[LoanRiskSummary] (
    [LoanType]       NVARCHAR (30)   NOT NULL,
    [CreditBand]     NVARCHAR (20)   NOT NULL,
    [AvgDefaultRate] DECIMAL (5, 4)  NOT NULL,
    [LoanCount]      INT             NOT NULL,
    [AvgDaysPastDue] FLOAT (53)      NOT NULL,
    [AtRiskBalance]  DECIMAL (18, 2) NOT NULL,
    CONSTRAINT [PK_LoanRiskSummary] PRIMARY KEY CLUSTERED ([LoanType] ASC, [CreditBand] ASC)
);


GO

