-- Ensure schema exists
IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = 'care')
BEGIN
    EXEC('CREATE SCHEMA care AUTHORIZATION dbo;');
END
GO

-- Create archive table if missing
IF OBJECT_ID('care.PatientCarePlanArchive','U') IS NULL
BEGIN
    CREATE TABLE care.PatientCarePlanArchive
    (
        PatientCarePlanArchiveId BIGINT IDENTITY(1,1) NOT NULL
            CONSTRAINT PK_PatientCarePlanArchive PRIMARY KEY,

        -- Optional linkage back to the live table (keep nullable if not enforced)
        PatientCarePlanId        BIGINT         NULL,
            -- Uncomment to enforce FK if the base table exists and is stable:
            -- CONSTRAINT FK_PCPA_PCP FOREIGN KEY (PatientCarePlanId) REFERENCES care.PatientCarePlan(PatientCarePlanId),

        PatientId                 NVARCHAR(64)  NOT NULL,

        -- SQL Server has no native JSON type. Use NVARCHAR and validate with ISJSON.
        CarePlanJson              NVARCHAR(MAX) NOT NULL,
        DoctorNotes               NVARCHAR(MAX) NULL,

        -- New large fixed-length filler column to drive space consumption
        Pad7000                   CHAR(7000)    NOT NULL
            CONSTRAINT DF_PCPA_Pad7000 DEFAULT (REPLICATE('X',7000)),

        -- Audit fields
        ClinicianUser             SYSNAME       NOT NULL
            CONSTRAINT DF_PCPA_ClinicianUser DEFAULT (SUSER_SNAME()),

        ClinicianRole             NVARCHAR(50)  NOT NULL
            CONSTRAINT DF_PCPA_ClinicianRole DEFAULT ('MD'),

        SignedUtc                 DATETIME2(3)  NOT NULL
            CONSTRAINT DF_PCPA_SignedUtc DEFAULT (SYSUTCDATETIME()),
        -- Guardrails
        CONSTRAINT CK_PCPA_Role CHECK (ClinicianRole IN ('MD','DO','PA')),
        CONSTRAINT CK_PCPA_JsonValid CHECK (ISJSON(CarePlanJson) = 1)
    );
END
GO

--===== CONFIGURE YOUR LOAD =====
DECLARE @TargetSizeGB       bigint = 500;     -- Change for testing (e.g., 2 or 5 first)
DECLARE @BatchRows          int    = 50000;   -- Tune to your IO/log capacity
DECLARE @PauseMsBetweenBatches int  = 0;      -- e.g., 250-1000 if you need to throttle
DECLARE @ShowProgressEveryBatches int = 20;   -- Print progress every N batches
--===== INTERNALS =====
DECLARE @TargetBytes bigint = @TargetSizeGB * 1024 * 1024 * 1024;
DECLARE @objId       int    = OBJECT_ID('care.PatientCarePlanArchive','U');
IF @objId IS NULL
BEGIN
    RAISERROR('care.PatientCarePlanArchive does not exist.', 16, 1);
    RETURN;
END

-- Helper: current reserved bytes for this table
DECLARE @getReservedBytes TABLE (reserved_bytes bigint);
DECLARE @reserved_bytes bigint, @batchNo bigint = 0;

-- Optional: small warm-up pause for visibility
-- WAITFOR DELAY '00:00:02';

WHILE 1 = 1
BEGIN
    -- Insert a batch using a set-based generator.
    ;WITH
    -- Use GENERATE_SERIES if available (SQL Server 2022+/Azure SQL). If not, see fallback below.
    N AS (
        SELECT value AS n
        FROM GENERATE_SERIES(1, @BatchRows)
    ),
    R AS (
        SELECT
            -- PatientId: random-like but simple
            PatientId = CONCAT(N'P', RIGHT('0000000000' + CONVERT(varchar(10), ABS(CHECKSUM(NEWID()))), 10)),

            -- Small, valid JSON with random-ish vitals
            CarePlanJson = CONCAT(
                 N'{"encounterId":"', CONVERT(nvarchar(36), NEWID()), 
                 N'","bp":', CONVERT(nvarchar(3), 90 + ABS(CHECKSUM(NEWID())) % 80),
                 N',"hr":', CONVERT(nvarchar(3), 50 + ABS(CHECKSUM(NEWID())) % 80),
                 N',"o2":', CONVERT(nvarchar(2), 92 + ABS(CHECKSUM(NEWID())) % 8),
                 N'}'
            ),

            -- Random-looking 7,000 chars: build a ~1,100-char pattern then replicate
            Pad7000 = LEFT(
                        REPLICATE(
                            CONCAT(
                                CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()),
                                CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()),
                                CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()),
                                CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()),
                                CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()),
                                CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()),
                                CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()),
                                CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()),
                                CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()),
                                CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID()), CONVERT(varchar(36), NEWID())
                            ),
                            7  -- ~ 30 GUIDs * 36 * 7 ≈ 7,560 chars, then trimmed to 7,000
                        ),
                        7000
                      )

            -- DoctorNotes defaults to NULL to avoid NVARCHAR(MAX) LOB growth dominating the size.
            -- ClinicianUser/Role/SignedUtc use defaults.
        FROM N
    )
    INSERT INTO care.PatientCarePlanArchive WITH (TABLOCK)
        (PatientId, CarePlanJson, Pad7000)
    SELECT PatientId, CarePlanJson, Pad7000
    FROM R
    OPTION (MAXDOP 1);  -- Consider raising/removing depending on your server

    SET @batchNo += 1;

    -- Recompute reserved size
    DELETE FROM @getReservedBytes;
    INSERT INTO @getReservedBytes (reserved_bytes)
    SELECT SUM(reserved_page_count) * 8192
    FROM sys.dm_db_partition_stats
    WHERE object_id = @objId;

    SELECT @reserved_bytes = reserved_bytes FROM @getReservedBytes;

    IF (@batchNo % @ShowProgressEveryBatches = 0)
    BEGIN
        DECLARE @gb decimal(18,2) = CONVERT(decimal(18,2), @reserved_bytes / 1024.0 / 1024.0 / 1024.0);
        PRINT CONCAT('Batch ', @batchNo, ' | Reserved ~ ', @gb, ' GB');
    END

    IF @reserved_bytes IS NOT NULL AND @reserved_bytes >= @TargetBytes
        BREAK;

    IF @PauseMsBetweenBatches > 0
        WAITFOR DELAY CONCAT('00:00:', RIGHT('00' + CONVERT(varchar(2), @PauseMsBetweenBatches / 1000), 2), '.', RIGHT('000' + CONVERT(varchar(3), @PauseMsBetweenBatches % 1000), 3));
END;

-- Final report
DECLARE @finalGB decimal(18,2) =
    (SELECT CONVERT(decimal(18,2), SUM(reserved_page_count) * 8192.0 / 1024 / 1024 / 1024)
     FROM sys.dm_db_partition_stats WHERE object_id = @objId);

PRINT CONCAT('Done. Table reserved size ~ ', @finalGB, ' GB.');
``