CREATE TABLE [dbo].[LoanApplications] (
    [ApplicationId]   BIGINT          IDENTITY (1, 1) NOT NULL,
    [ApplicantId]     INT             NOT NULL,
    [LoanType]        NVARCHAR (30)   NOT NULL,
    [RequestedAmount] DECIMAL (18, 2) NOT NULL,
    [TermMonths]      INT             NOT NULL,
    [LoanPurpose]     NVARCHAR (200)  NULL,
    [Channel]         NVARCHAR (20)   DEFAULT ('Web') NOT NULL,
    [ApplicationDate] DATETIME2 (7)   DEFAULT (sysutcdatetime()) NOT NULL,
    [Status]          NVARCHAR (20)   DEFAULT ('Pending') NOT NULL,
    CONSTRAINT [PK_LoanApplications] PRIMARY KEY CLUSTERED ([ApplicantId] ASC, [ApplicationId] ASC),
    CONSTRAINT [FK_LoanApplications_Applicants] FOREIGN KEY ([ApplicantId]) REFERENCES [dbo].[Applicants] ([ApplicantId])
);


GO

