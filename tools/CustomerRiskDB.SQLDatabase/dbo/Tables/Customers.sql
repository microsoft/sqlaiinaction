CREATE TABLE [dbo].[Customers] (
    [CustomerId]      INT            IDENTITY (1, 1) NOT NULL,
    [FirstName]       NVARCHAR (100) NOT NULL,
    [LastName]        NVARCHAR (100) NOT NULL,
    [Email]           NVARCHAR (256) NOT NULL,
    [PhoneNumber]     NVARCHAR (20)  NULL,
    [CustomerSegment] NVARCHAR (50)  DEFAULT ('Standard') NOT NULL,
    [Region]          NVARCHAR (50)  DEFAULT ('US-West') NOT NULL,
    [OnboardedDate]   DATETIME2 (7)  DEFAULT (sysutcdatetime()) NOT NULL,
    [IsActive]        BIT            DEFAULT ((1)) NOT NULL,
    PRIMARY KEY CLUSTERED ([CustomerId] ASC)
);


GO

