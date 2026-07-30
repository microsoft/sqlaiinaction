CREATE TABLE [dbo].[MonthlyPortfolioSnapshot] (
    [SnapshotMonth]    DATE            NOT NULL,
    [LoanType]         NVARCHAR (30)   NOT NULL,
    [Region]           NVARCHAR (50)   NOT NULL,
    [Channel]          NVARCHAR (20)   NOT NULL,
    [CreditScoreBand]  NVARCHAR (20)   NOT NULL,
    [ActiveLoanCount]  INT             NOT NULL,
    [TotalOutstanding] DECIMAL (18, 2) NOT NULL,
    [TotalPayments]    DECIMAL (18, 2) NOT NULL,
    [TotalDefaults]    INT             NOT NULL,
    [AvgDaysPastDue]   DECIMAL (8, 2)  NOT NULL,
    [DefaultRate]      DECIMAL (5, 4)  NOT NULL,
    [WeightedAvgRate]  DECIMAL (5, 2)  NOT NULL,
    [PortfolioAtRisk]  DECIMAL (18, 2) NOT NULL,
    [ProvisionAmount]  DECIMAL (18, 2) NOT NULL
);


GO

CREATE CLUSTERED COLUMNSTORE INDEX [CCI_MonthlyPortfolioSnapshot]
    ON [dbo].[MonthlyPortfolioSnapshot];


GO

