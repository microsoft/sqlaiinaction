CREATE TABLE [dbo].[PageLatchSnapshots] (
    [SnapshotId]     INT            IDENTITY (1, 1) NOT NULL,
    [CapturedAt]     DATETIME2 (7)  DEFAULT (sysutcdatetime()) NULL,
    [SessionId]      INT            NULL,
    [WaitType]       NVARCHAR (120) NULL,
    [WaitDurationMs] BIGINT         NULL,
    [DatabaseId]     INT            NULL,
    [FileId]         INT            NULL,
    [PageId]         BIGINT         NULL,
    PRIMARY KEY CLUSTERED ([SnapshotId] ASC)
);


GO

