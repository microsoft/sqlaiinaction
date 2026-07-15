/* ============================================================================
   ZavaClinIQ – Step 2: Schema (Tables, Constraints, Indexes, Roles, Grants)

   Creates:
     content schema  – clinical evidence (Document, Chunk, ChunkEmbedding)
     care    schema  – care plans (PatientCarePlan, CarePlanLedger, PatientVitals)
     Roles & grants  – role_ai_model_admin, role_content_reader, role_care_*

   No external model, no seed data, no procs in this script.

   Run against:  zavacliniq
============================================================================ */

USE zavacliniq;
GO

/* ========================================================================== */
/* 1) KNOWLEDGE BASE: documents, chunks, embeddings (NO PHI)                  */
/* ========================================================================== */
IF SCHEMA_ID('content') IS NULL EXEC('CREATE SCHEMA content');
GO

DROP TABLE IF EXISTS content.Document;
GO
CREATE TABLE content.Document (
    DocumentId        BIGINT            IDENTITY PRIMARY KEY,
    ExternalRef       NVARCHAR(200)     NULL,
    Title             NVARCHAR(400)     NOT NULL,
    DocType           NVARCHAR(50)      NOT NULL,  -- SOP | Manual | Policy | Guideline
    Specialty         NVARCHAR(100)     NULL,
    DeviceModel       NVARCHAR(100)     NULL,
    Language          NVARCHAR(10)      NOT NULL DEFAULT (N'en'),
    ClinicScope       NVARCHAR(100)     NULL,
    VersionLabel      NVARCHAR(50)      NULL,
    EffectiveFrom     DATE              NULL,
    EffectiveTo       DATE              NULL,
    IsActive          BIT               NOT NULL DEFAULT (1),
    ContentHash       VARBINARY(32)     NULL,
    CreatedUtc        DATETIME2(3)      NOT NULL DEFAULT (SYSUTCDATETIME()),
    UpdatedUtc        DATETIME2(3)      NOT NULL DEFAULT (SYSUTCDATETIME())
);
GO
CREATE INDEX IX_Document_Filter ON content.Document (IsActive, Language, Specialty, DocType, ClinicScope);
GO

DROP TABLE IF EXISTS content.Chunk;
GO
CREATE TABLE content.Chunk (
    ChunkId           BIGINT            IDENTITY PRIMARY KEY,
    DocumentId        BIGINT            NOT NULL REFERENCES content.Document(DocumentId),
    ChunkOrd          INT               NOT NULL,
    ChunkText         NVARCHAR(MAX)     NOT NULL,
    TokenCount        INT               NULL,
    Language          NVARCHAR(10)      NOT NULL,
    ClinicScope       NVARCHAR(100)     NULL,
    CreatedUtc        DATETIME2(3)      NOT NULL DEFAULT (SYSUTCDATETIME()),
    UpdatedUtc        DATETIME2(3)      NOT NULL DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT UX_Chunk_Doc_Ord UNIQUE (DocumentId, ChunkOrd)
);
GO
CREATE INDEX IX_Chunk_Filter ON content.Chunk (Language, ClinicScope);
GO

DROP TABLE IF EXISTS content.ChunkEmbedding;
GO
CREATE TABLE content.ChunkEmbedding (
    EmbeddingId       INT               IDENTITY PRIMARY KEY CLUSTERED,
    ChunkId           BIGINT            NOT NULL REFERENCES content.Chunk(ChunkId),
    Embedding         VECTOR(1024)      NOT NULL
);
GO

/* ========================================================================== */
/* 2) CARE: care plans, sign-offs, ledger, vitals                             */
/* ========================================================================== */
IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = N'care')
    EXEC ('CREATE SCHEMA care AUTHORIZATION dbo;');
GO

IF OBJECT_ID('care.PatientCarePlan','U') IS NULL
BEGIN
    CREATE TABLE care.PatientCarePlan
    (
        PatientCarePlanId  BIGINT        IDENTITY(1,1) PRIMARY KEY,
        PatientId          NVARCHAR(64)  NOT NULL,
        CarePlanJson       JSON          NOT NULL,
        DoctorNotes        NVARCHAR(MAX) NULL,
        ClinicianUser      SYSNAME       NOT NULL
            CONSTRAINT DF_PatientCarePlan_ClinicianUser DEFAULT (SUSER_SNAME()),
        ClinicianRole      NVARCHAR(50)  NOT NULL
            CONSTRAINT DF_PatientCarePlan_ClinicianRole DEFAULT ('MD'),
        SignedUtc          DATETIME2(3)  NOT NULL
            CONSTRAINT DF_PatientCarePlan_SignedUtc DEFAULT (SYSUTCDATETIME()),
        CONSTRAINT CK_PatientCarePlan_JsonValid CHECK (ISJSON(CarePlanJson) = 1),
        CONSTRAINT CK_PatientCarePlan_Role      CHECK (ClinicianRole IN ('MD','DO','PA'))
    );

    CREATE INDEX IX_PatientCarePlan_Patient_SignedUtc
        ON care.PatientCarePlan (PatientId, SignedUtc DESC)
        INCLUDE (ClinicianUser, ClinicianRole);
END
GO

/* Append-only ledger for AI care-plan runs (immutable audit) */
DROP TABLE IF EXISTS care.CarePlanLedger;
GO
CREATE TABLE care.CarePlanLedger
(
    CarePlanId        BIGINT           IDENTITY(1,1) PRIMARY KEY,
    PatientId         NVARCHAR(64)     NOT NULL,
    Prompt            NVARCHAR(MAX)    NOT NULL,
    PatientJson       NVARCHAR(MAX)    NOT NULL,
    PlanJson          NVARCHAR(MAX)    NULL,
    EvidenceJson      NVARCHAR(MAX)    NULL,
    Model             NVARCHAR(200)    NOT NULL DEFAULT (N'phi-4'),
    InferenceUrl      NVARCHAR(4000)   NOT NULL DEFAULT (N'https://localhost:8445/v1/chat/completions'),
    HttpStatus        INT              NULL,
    RawResponse       NVARCHAR(MAX)    NULL,
    CreatedUtc        DATETIME2(3)     NOT NULL DEFAULT (SYSUTCDATETIME())
)
WITH (LEDGER = ON (APPEND_ONLY = ON));
GO

CREATE INDEX IX_CarePlanLedger_Patient ON care.CarePlanLedger (PatientId, CreatedUtc DESC);
GO
CREATE INDEX IX_CarePlanLedger_Created ON care.CarePlanLedger (CreatedUtc DESC, PatientId);
GO

DROP TABLE IF EXISTS care.PatientVitals;
GO
CREATE TABLE care.PatientVitals
(
    PatientId         NVARCHAR(64)     NOT NULL,
    PatientVitals     JSON             NOT NULL
);
GO

/* ========================================================================== */
/* 3) Roles & grants                                                          */
/* ========================================================================== */
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = 'role_ai_model_admin')
    CREATE ROLE role_ai_model_admin AUTHORIZATION dbo;
GO
GRANT CREATE EXTERNAL MODEL     TO role_ai_model_admin;
GRANT ALTER ANY EXTERNAL MODEL  TO role_ai_model_admin;
GO

IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = 'role_content_reader')
    CREATE ROLE role_content_reader AUTHORIZATION dbo;
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = 'role_care_author')
    CREATE ROLE role_care_author AUTHORIZATION dbo;
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = 'role_care_sync')
    CREATE ROLE role_care_sync AUTHORIZATION dbo;
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = 'role_care_signer')
    CREATE ROLE role_care_signer AUTHORIZATION dbo;
GO

GRANT SELECT  ON SCHEMA::content TO role_content_reader;
GRANT EXECUTE ON SCHEMA::care    TO role_care_author;
GO
