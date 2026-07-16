/* ============================================================================
   ZavaHospital – Step 14: Build Verification (14_verify.sql)

   Read-only post-deploy gate, run as the final deploy step against zavahospital.
   Asserts every object and seed set the earlier scripts should have produced.
   On any failure it RAISERRORs at severity 16 so `sqlcmd -b` returns a
   non-zero exit code and Deploy-ZavaHospital.ps1 stops.

   No USE statement — relies on -d / connection context (Azure SQL compatible).

   Run against:  zavahospital
============================================================================ */
SET NOCOUNT ON;

DECLARE @fail int = 0;
DECLARE @patients int, @encounters int, @notes int, @encVec int, @encVecNull int,
        @noteEmb int;

SELECT @patients   = COUNT(*) FROM core.Patients;
SELECT @encounters = COUNT(*) FROM core.Encounters;
SELECT @notes      = COUNT(*) FROM clinical.DoctorNotes;
SELECT @encVec     = COUNT(*) FROM clinical.EncounterVectors;
SELECT @encVecNull = COUNT(*) FROM clinical.EncounterVectors WHERE NarrativeEmbedding IS NULL;
SELECT @noteEmb    = COUNT(*) FROM clinical.DoctorNotesEmbeddings WHERE Embedding IS NOT NULL;

-- 1) Schemas present
IF SCHEMA_ID('core') IS NOT NULL AND SCHEMA_ID('clinical') IS NOT NULL
   AND SCHEMA_ID('ref') IS NOT NULL AND SCHEMA_ID('sec') IS NOT NULL
    PRINT 'PASS  schemas core/clinical/ref/sec';
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  one or more schemas (core/clinical/ref/sec) missing'; END

-- 2) Core seed data present
IF @patients > 0   PRINT 'PASS  core.Patients             = ' + CONVERT(varchar,@patients);
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  core.Patients is empty'; END

IF @encounters > 0 PRINT 'PASS  core.Encounters           = ' + CONVERT(varchar,@encounters);
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  core.Encounters is empty'; END

IF @notes > 0      PRINT 'PASS  clinical.DoctorNotes      = ' + CONVERT(varchar,@notes);
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  clinical.DoctorNotes is empty'; END

-- 3) Encounter embeddings generated (proves 07_genembeddings ran against NIM)
IF @encVec > 0 AND @encVecNull = 0
    PRINT 'PASS  clinical.EncounterVectors = ' + CONVERT(varchar,@encVec) + ' (no NULL vectors)';
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  EncounterVectors empty or has NULL embeddings ('
    + CONVERT(varchar,@encVec) + ' rows, ' + CONVERT(varchar,@encVecNull) + ' NULL)'; END

-- 4) Doctor-note embeddings — one per note (proves 11_embeddingtable ran against NIM)
IF @notes > 0 AND @noteEmb = @notes
    PRINT 'PASS  DoctorNotesEmbeddings     = ' + CONVERT(varchar,@noteEmb) + ' / ' + CONVERT(varchar,@notes);
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  DoctorNotesEmbeddings ' + CONVERT(varchar,@noteEmb)
    + ' != DoctorNotes ' + CONVERT(varchar,@notes); END

-- 5) External embedding model registered (points at NVIDIA NIM on AKS)
IF EXISTS (SELECT 1 FROM sys.external_models WHERE name = N'NIMEmbeddingModel')
    PRINT 'PASS  EXTERNAL MODEL NIMEmbeddingModel';
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  EXTERNAL MODEL NIMEmbeddingModel missing'; END

-- 6) Vector indexes built (sys.vector_indexes — SQL Server 2025)
IF EXISTS (SELECT 1 FROM sys.vector_indexes WHERE name = N'encounter_vector_index')
    PRINT 'PASS  VECTOR INDEX encounter_vector_index';
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  VECTOR INDEX encounter_vector_index missing'; END

IF EXISTS (SELECT 1 FROM sys.vector_indexes WHERE name = N'doctornotes_vector_index')
    PRINT 'PASS  VECTOR INDEX doctornotes_vector_index';
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  VECTOR INDEX doctornotes_vector_index missing'; END

-- 7) Stored procedures
IF OBJECT_ID('clinical.usp_findsimilarcases','P') IS NOT NULL
    PRINT 'PASS  PROC clinical.usp_findsimilarcases';
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  PROC clinical.usp_findsimilarcases missing'; END

IF OBJECT_ID('clinical.usp_clinical_recommendation','P') IS NOT NULL
    PRINT 'PASS  PROC clinical.usp_clinical_recommendation';
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  PROC clinical.usp_clinical_recommendation missing'; END

IF OBJECT_ID('clinical.usp_search_doctor_notes','P') IS NOT NULL
    PRINT 'PASS  PROC clinical.usp_search_doctor_notes';
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  PROC clinical.usp_search_doctor_notes missing'; END

IF @fail > 0
    RAISERROR('ZavaHospital verification FAILED: %d check(s) did not pass.', 16, 1, @fail);
ELSE
    PRINT '=== ZavaHospital verification PASSED - all checks green. ===';
GO
