/* ========================================================================== */
/* 2) CARE PLAN OLTP (edge) + OUTBOX + AI INVOCATION LOG                      */
/* ========================================================================== */
IF SCHEMA_ID('care') IS NULL EXEC('CREATE SCHEMA care');
GO
DROP TABLE IF EXISTS content.CarePlan;
GO
CREATE TABLE care.CarePlan (
    CarePlanId     BIGINT IDENTITY PRIMARY KEY,
    PatientRef     NVARCHAR(64) NOT NULL,   -- OPRS identifiers (no PHI)
    VisitRef       NVARCHAR(64) NOT NULL,
    Status         VARCHAR(16)  NOT NULL DEFAULT ('Draft'),  -- Draft|Submitted|Committed|Synced
    CreatedBy      NVARCHAR(200) NOT NULL,  -- staff UPN/principal
    CreatedUtc     DATETIME2(3)  NOT NULL DEFAULT (SYSUTCDATETIME()),
    LastUpdatedUtc DATETIME2(3)  NOT NULL DEFAULT (SYSUTCDATETIME()),
    Version        ROWVERSION,
    CONSTRAINT CK_care_Status CHECK (Status IN ('Draft','Submitted','Committed','Synced'))
);
GO
CREATE INDEX IX_CarePlan_VisitRef ON care.CarePlan (VisitRef);
GO

DROP TABLE IF EXISTS care.CarePlanItem;
GO
CREATE TABLE care.CarePlanItem (
    ItemId         BIGINT IDENTITY PRIMARY KEY,
    CarePlanId     BIGINT NOT NULL REFERENCES care.CarePlan(CarePlanId),
    ItemType       VARCHAR(30)  NOT NULL,        -- Goal|Intervention|Order|Instruction
    Source         VARCHAR(20)  NOT NULL,        -- Vector|Manual|Template|AI
    SourceRef      NVARCHAR(200) NULL,           -- e.g., 'ChunkId:12345'
    Title          NVARCHAR(400) NOT NULL,
    Detail         NVARCHAR(MAX) NULL,
    Priority       VARCHAR(10)   NULL,           -- High|Med|Low
    SequenceNo     INT           NOT NULL DEFAULT (1),
    CreatedUtc     DATETIME2(3)  NOT NULL DEFAULT (SYSUTCDATETIME())
);
GO
CREATE INDEX IX_CarePlanItem_ByPlan ON care.CarePlanItem (CarePlanId, SequenceNo);
GO

DROP TABLE IF EXISTS care.OutboxEvent;
GO
CREATE TABLE care.OutboxEvent (
    EventId        BIGINT IDENTITY PRIMARY KEY,
    CarePlanId     BIGINT NOT NULL REFERENCES care.CarePlan(CarePlanId),
    EdgeEventKey   UNIQUEIDENTIFIER NOT NULL,     -- idempotency key for OPRS
    EventType      VARCHAR(40)  NOT NULL,         -- 'CarePlanCommitted'
    PayloadJson    NVARCHAR(MAX) NOT NULL,
    CreatedUtc     DATETIME2(3) NOT NULL DEFAULT (SYSUTCDATETIME()),
    ProcessedUtc   DATETIME2(3) NULL,
    CONSTRAINT UX_Outbox_Unique UNIQUE (EdgeEventKey)
);
GO

/* NEW: Sign‑off & Notes */
DROP TABLE IF EXISTS care.CarePlanSignOff;
GO
CREATE TABLE care.CarePlanSignOff
(
    SignOffId        BIGINT IDENTITY PRIMARY KEY,
    CarePlanId       BIGINT         NOT NULL REFERENCES care.CarePlan(CarePlanId),
    SignedBy         NVARCHAR(200)  NOT NULL,      -- doctor UPN
    ClinicalRole     NVARCHAR(100)  NOT NULL,      -- MD/DO/NP/PA
    SignNote         NVARCHAR(1000) NULL,
    ESignatureMethod NVARCHAR(30)   NULL,          -- Attested|PKI|PIN...
    ESignatureHash   VARBINARY(64)  NULL,
    SignedUtc        DATETIME2(3)   NOT NULL DEFAULT SYSUTCDATETIME()
);
GO

DROP TABLE IF EXISTS care.CarePlanNote;
GO
CREATE TABLE care.CarePlanNote
(
    NoteId           BIGINT IDENTITY PRIMARY KEY,
    CarePlanId       BIGINT         NOT NULL REFERENCES care.CarePlan(CarePlanId),
    ItemId           BIGINT         NULL  REFERENCES care.CarePlanItem(ItemId),
    NoteType         NVARCHAR(40)   NOT NULL DEFAULT N'General',
    NoteText         NVARCHAR(MAX)  NOT NULL,
    CreatedBy        NVARCHAR(200)  NOT NULL,
    CreatedUtc       DATETIME2(3)   NOT NULL DEFAULT SYSUTCDATETIME()
);
GO

/* ========================================================================== */
/* 3) STORED PROCEDURES                                                       */
/* ========================================================================== */

/* 3C) OLTP authoring: draft, add item, submit, commit, mark outbox */
CREATE OR ALTER PROCEDURE care.usp_GetOrCreateDraft
(
    @PatientRef NVARCHAR(64),
    @VisitRef   NVARCHAR(64),
    @CreatedBy  NVARCHAR(200),
    @CarePlanId BIGINT OUTPUT
)
AS
BEGIN
    SET NOCOUNT ON;

    SELECT TOP(1) @CarePlanId = CarePlanId
    FROM care.CarePlan
    WHERE PatientRef=@PatientRef AND VisitRef=@VisitRef AND Status='Draft';

    IF @CarePlanId IS NULL
    BEGIN
        INSERT INTO care.CarePlan (PatientRef, VisitRef, CreatedBy)
        VALUES (@PatientRef, @VisitRef, @CreatedBy);
        SET @CarePlanId = SCOPE_IDENTITY();
    END
END
GO

CREATE OR ALTER PROCEDURE care.usp_AddItem
(
    @CarePlanId BIGINT,
    @ItemType   VARCHAR(30),
    @Source     VARCHAR(20),
    @SourceRef  NVARCHAR(200) = NULL,
    @Title      NVARCHAR(400),
    @Detail     NVARCHAR(MAX) = NULL,
    @Priority   VARCHAR(10)   = NULL
)
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @seq INT =
      ISNULL((SELECT MAX(SequenceNo) FROM care.CarePlanItem WHERE CarePlanId=@CarePlanId), 0) + 1;

    INSERT INTO care.CarePlanItem (CarePlanId, ItemType, Source, SourceRef, Title, Detail, Priority, SequenceNo)
    VALUES (@CarePlanId, @ItemType, @Source, @SourceRef, @Title, @Detail, @Priority, @seq);
END
GO

CREATE OR ALTER PROCEDURE care.usp_SubmitCarePlan
(
    @CarePlanId BIGINT,
    @ExpectedVersion ROWVERSION
)
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON; BEGIN TRAN;

    UPDATE care.CarePlan
      SET Status='Submitted', LastUpdatedUtc=SYSUTCDATETIME()
    WHERE CarePlanId=@CarePlanId AND Version=@ExpectedVersion;

    IF @@ROWCOUNT = 0
    BEGIN ROLLBACK; THROW 50001, 'Concurrency conflict or plan not found.', 1; END

    COMMIT;
END
GO

CREATE OR ALTER PROCEDURE care.usp_CommitCarePlan
(
    @CarePlanId     BIGINT,
    @ExpectedVersion ROWVERSION,
    @EdgeEventKey   UNIQUEIDENTIFIER
)
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON; BEGIN TRAN;

    UPDATE care.CarePlan
      SET Status='Committed', LastUpdatedUtc=SYSUTCDATETIME()
    WHERE CarePlanId=@CarePlanId AND Version=@ExpectedVersion
      AND Status IN ('Draft','Submitted');

    IF @@ROWCOUNT = 0
    BEGIN ROLLBACK; THROW 50002, 'Plan not in a committable state or version mismatch.', 1; END

    DECLARE @payload NVARCHAR(MAX) =
      (SELECT p.CarePlanId, p.PatientRef, p.VisitRef, p.CreatedBy, p.CreatedUtc,
              (SELECT ItemType, Source, SourceRef, Title, Detail, Priority, SequenceNo
               FROM care.CarePlanItem i
               WHERE i.CarePlanId=p.CarePlanId
               ORDER BY i.SequenceNo
               FOR JSON PATH) AS Items
       FROM care.CarePlan p
       WHERE p.CarePlanId=@CarePlanId
       FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);

    INSERT INTO care.OutboxEvent (CarePlanId, EdgeEventKey, EventType, PayloadJson)
    VALUES (@CarePlanId, @EdgeEventKey, 'CarePlanCommitted', @payload);

    COMMIT;
END
GO

CREATE OR ALTER PROCEDURE care.usp_MarkOutboxProcessed
(
    @EdgeEventKey UNIQUEIDENTIFIER
)
AS
BEGIN
    UPDATE care.OutboxEvent
      SET ProcessedUtc = SYSUTCDATETIME()
    WHERE EdgeEventKey = @EdgeEventKey AND ProcessedUtc IS NULL;
END
GO

/* 3D) Notes (plan/item) */
CREATE OR ALTER PROCEDURE care.usp_AddPlanNote
(
    @CarePlanId BIGINT,
    @NoteType   NVARCHAR(40) = N'General',
    @NoteText   NVARCHAR(MAX),
    @CreatedBy  NVARCHAR(200)
)
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM care.CarePlan WHERE CarePlanId=@CarePlanId)
        THROW 50020, 'Care plan not found.', 1;

    INSERT INTO care.CarePlanNote (CarePlanId, ItemId, NoteType, NoteText, CreatedBy)
    VALUES (@CarePlanId, NULL, @NoteType, @NoteText, @CreatedBy);
END
GO

CREATE OR ALTER PROCEDURE care.usp_AddItemNote
(
    @ItemId    BIGINT,
    @NoteType  NVARCHAR(40) = N'General',
    @NoteText  NVARCHAR(MAX),
    @CreatedBy NVARCHAR(200)
)
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM care.CarePlanItem WHERE ItemId=@ItemId)
        THROW 50021, 'Care plan item not found.', 1;

    DECLARE @CarePlanId BIGINT =
        (SELECT CarePlanId FROM care.CarePlanItem WHERE ItemId=@ItemId);

    INSERT INTO care.CarePlanNote (CarePlanId, ItemId, NoteType, NoteText, CreatedBy)
    VALUES (@CarePlanId, @ItemId, @NoteType, @NoteText, @CreatedBy);
END
GO

/* 3E) Doctor sign‑off → commit + outbox (atomic) */
CREATE OR ALTER PROCEDURE care.usp_DoctorSignOffCarePlan
(
    @CarePlanId        BIGINT,
    @ExpectedVersion   ROWVERSION,
    @SignedBy          NVARCHAR(200),      -- doctor UPN
    @ClinicalRole      NVARCHAR(100),      -- MD/DO/NP/PA
    @SignNote          NVARCHAR(1000) = NULL,
    @ESignatureMethod  NVARCHAR(30)  = NULL,
    @ESignatureHash    VARBINARY(64) = NULL,
    @EdgeEventKey      UNIQUEIDENTIFIER
)
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON; BEGIN TRAN;

    IF NOT EXISTS (SELECT 1 FROM care.CarePlan WHERE CarePlanId=@CarePlanId)
        BEGIN ROLLBACK; THROW 50030, 'Care plan not found.', 1; END

    IF NOT EXISTS (SELECT 1 FROM care.CarePlanItem WHERE CarePlanId=@CarePlanId)
        BEGIN ROLLBACK; THROW 50031, 'Care plan has no items to sign off.', 1; END

    UPDATE care.CarePlan
       SET Status         = 'Committed',
           LastUpdatedUtc = SYSUTCDATETIME()
     WHERE CarePlanId     = @CarePlanId
       AND Version        = @ExpectedVersion
       AND Status IN ('Submitted','Draft');

    IF @@ROWCOUNT = 0
        BEGIN ROLLBACK; THROW 50032, 'Plan not in a committable state or version mismatch.', 1; END

    INSERT INTO care.CarePlanSignOff
        (CarePlanId, SignedBy, ClinicalRole, SignNote, ESignatureMethod, ESignatureHash)
    VALUES (@CarePlanId, @SignedBy, @ClinicalRole, @SignNote, @ESignatureMethod, @ESignatureHash);

    DECLARE @payload NVARCHAR(MAX) =
      (SELECT p.CarePlanId, p.PatientRef, p.VisitRef, p.CreatedBy, p.CreatedUtc,
              (SELECT ItemType, Source, SourceRef, Title, Detail, Priority, SequenceNo
               FROM care.CarePlanItem i
               WHERE i.CarePlanId=p.CarePlanId
               ORDER BY i.SequenceNo
               FOR JSON PATH) AS Items,
              (SELECT SignedBy, ClinicalRole, SignNote, ESignatureMethod, SignedUtc
               FROM care.CarePlanSignOff s
               WHERE s.CarePlanId=p.CarePlanId
               ORDER BY s.SignedUtc
               FOR JSON PATH) AS Signatures
       FROM care.CarePlan p
       WHERE p.CarePlanId=@CarePlanId
       FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);

    INSERT INTO care.OutboxEvent (CarePlanId, EdgeEventKey, EventType, PayloadJson)
    VALUES (@CarePlanId, @EdgeEventKey, 'CarePlanCommitted', @payload);

    COMMIT;
END
GO

/* Ensure the schema exists */
IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = N'care')
EXEC ('CREATE SCHEMA care AUTHORIZATION dbo;');
GO

