CREATE TABLE [dbo].[BlockingSnapshots] (
    [SnapshotId]        INT            IDENTITY (1, 1) NOT NULL,
    [CapturedAt]        DATETIME2 (7)  DEFAULT (sysutcdatetime()) NULL,
    [BlockedSessionId]  INT            NULL,
    [BlockingSessionId] INT            NULL,
    [WaitType]          NVARCHAR (120) NULL,
    [WaitTimeMs]        BIGINT         NULL,
    [WaitResource]      NVARCHAR (256) NULL,
    [BlockedDbId]       INT            NULL,
    [BlockedObjectId]   INT            NULL,
    [BlockedIndexId]    INT            NULL,
    [BlockedObjectName] NVARCHAR (256) NULL,
    [BlockedIndexName]  NVARCHAR (256) NULL,
    [BlockedSqlText]    NVARCHAR (MAX) NULL,
    [BlockingSqlText]   NVARCHAR (MAX) NULL,
    [BlockedCmd]        NVARCHAR (32)  NULL,
    [BlockingCmd]       NVARCHAR (32)  NULL,
    PRIMARY KEY CLUSTERED ([SnapshotId] ASC)
);


GO

