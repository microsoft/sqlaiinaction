CREATE TABLE [dbo].[LoanDecisions] (
    [DecisionId]          BIGINT          IDENTITY (1, 1) NOT NULL,
    [ApplicationId]       BIGINT          NOT NULL,
    [RiskScore]           DECIMAL (5, 2)  NOT NULL,
    [RiskCategory]        NVARCHAR (20)   NOT NULL,
    [Decision]            NVARCHAR (30)   NOT NULL,
    [ApprovedAmount]      DECIMAL (18, 2) NULL,
    [ApprovedRate]        DECIMAL (5, 2)  NULL,
    [Narrative]           NVARCHAR (MAX)  NOT NULL,
    [SimilarLoanIds]      NVARCHAR (MAX)  NULL,
    [SimilarLoanCount]    INT             NULL,
    [SimilarApprovalRate] DECIMAL (5, 2)  NULL,
    [SimilarDefaultRate]  DECIMAL (5, 4)  NULL,
    [ModelVersion]        NVARCHAR (30)   DEFAULT ('gpt-4o-2025-08') NOT NULL,
    [ProcessingTimeMs]    INT             NULL,
    [DecidedAt]           DATETIME2 (7)   DEFAULT (sysutcdatetime()) NOT NULL,
    [DecidedBy]           NVARCHAR (50)   DEFAULT ('AI-AutoScore') NOT NULL,
    [AuditHash]           VARBINARY (32)  NULL,
    [ApplicantId]         INT             NOT NULL,
    CONSTRAINT [PK_LoanDecisions] PRIMARY KEY CLUSTERED ([ApplicantId] ASC, [DecisionId] ASC),
    CONSTRAINT [FK_LoanDecisions_Applicants] FOREIGN KEY ([ApplicantId]) REFERENCES [dbo].[Applicants] ([ApplicantId]),
    CONSTRAINT [FK_LoanDecisions_Applications] FOREIGN KEY ([ApplicantId], [ApplicationId]) REFERENCES [dbo].[LoanApplications] ([ApplicantId], [ApplicationId])
);


GO

