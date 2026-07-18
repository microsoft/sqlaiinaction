-- SET options ON so JSON/vector index DDL + DML on indexed tables don't hit
-- Msg 1934 under sqlcmd (which defaults QUOTED_IDENTIFIER OFF). Kept at top so
-- the script runs identically in sqlcmd, SSMS, and the MSSQL extension.
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET NUMERIC_ROUNDABORT OFF;
GO

/*============================================================================
  SQL and AI for Developers in Action — 00_setup.sql
  -----------------------------------------------------------------------------
  Creates the zavalivesitedb database against the Azure SQL container (localhost,14330).
  Idempotent: drops and recreates so you can iterate on schema while playing.

  Run order:
    00_setup.sql                          ← this file
    01_schema.sql                         ← tables + JSON indexes + EXTERNAL MODELs + procs
    02_seed_corpus.sql                    ← ~300 archive rows + ~20 runbooks (embedded)
    03_vector_indexes.sql                 ← DiskANN ×3 (after seed)
    04a_proc_generate_mitigation.sql      ← MCP tool proc (depends on 02+03)
    05_create_incident.sql                ← Beat 1 INSERT
    06_hybrid_search.sql                  ← Beat 2 (composed plan: vector + JSON)
    07_log_timeline.sql                   ← Beat 3 (append-only ledger timeline)

  Connection: localhost,14330  /  sa  /  <SA password from env>  /  TrustServerCertificate=Yes
============================================================================*/
USE master;
GO

-- NOTE: The Azure SQL Database engine (EngineEdition 5) enables
-- sp_invoke_external_rest_endpoint by default and does NOT support
-- sp_configure / RECONFIGURE (they raise Msg 40510, 'CONFIG not supported').
-- So there is no server-level toggle to set here — unlike SQL Server 2025 box
-- or Managed Instance, where you'd run:
--   EXEC sp_configure 'external rest endpoint enabled', 1; RECONFIGURE;

IF DB_ID(N'zavalivesitedb') IS NOT NULL
BEGIN
    PRINT '>>> Dropping existing zavalivesitedb database...';
    ALTER DATABASE zavalivesitedb SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE zavalivesitedb;
END
GO

PRINT '>>> Creating zavalivesitedb...';
CREATE DATABASE zavalivesitedb;
GO

ALTER DATABASE zavalivesitedb SET RECOVERY SIMPLE;
ALTER DATABASE zavalivesitedb SET QUERY_STORE = ON;
ALTER DATABASE zavalivesitedb SET QUERY_STORE (OPERATION_MODE = READ_WRITE);
GO

-- Match Azure SQL Database cloud defaults: ADR + RCSI + Optimized Locking.
-- The Azure SQL container inherits box defaults (all OFF), so we turn them on
-- explicitly. OPTIMIZED_LOCKING requires ADR + RCSI as prerequisites, so order
-- matters: ADR -> RCSI -> OL.
ALTER DATABASE zavalivesitedb SET ACCELERATED_DATABASE_RECOVERY = ON;
ALTER DATABASE zavalivesitedb SET READ_COMMITTED_SNAPSHOT ON WITH ROLLBACK IMMEDIATE;
ALTER DATABASE zavalivesitedb SET OPTIMIZED_LOCKING = ON;
GO

-- VECTOR_SEARCH and CREATE VECTOR INDEX are preview features in Azure SQL.
USE zavalivesitedb;
GO
ALTER DATABASE SCOPED CONFIGURATION SET PREVIEW_FEATURES = ON;
GO

PRINT '>>> zavalivesitedb created. Proceed with 01_schema.sql.';
GO
