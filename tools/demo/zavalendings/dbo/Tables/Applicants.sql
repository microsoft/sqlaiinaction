CREATE TABLE [dbo].[Applicants] (
    [ApplicantId]        INT             IDENTITY (1, 1) NOT NULL,
    [FirstName]          NVARCHAR (100)  NOT NULL,
    [LastName]           NVARCHAR (100)  NOT NULL,
    [Email]              NVARCHAR (256)  NOT NULL,
    [PhoneNumber]        NVARCHAR (20)   NULL,
    [DateOfBirth]        DATE            NULL,
    [AnnualIncome]       DECIMAL (18, 2) NOT NULL,
    [EmploymentStatus]   NVARCHAR (30)   DEFAULT ('Employed') NOT NULL,
    [EmploymentYears]    DECIMAL (4, 1)  NULL,
    [CreditScore]        INT             NOT NULL,
    [DebtToIncomeRatio]  DECIMAL (5, 2)  NULL,
    [Region]             NVARCHAR (50)   DEFAULT ('US-West') NOT NULL,
    [CreatedDate]        DATETIME2 (7)   DEFAULT (sysutcdatetime()) NOT NULL,
    [IsExistingCustomer] BIT             DEFAULT ((0)) NOT NULL,
    [LastReviewDate]     DATETIME2 (7)   NULL,
    PRIMARY KEY CLUSTERED ([ApplicantId] ASC)
);


GO

