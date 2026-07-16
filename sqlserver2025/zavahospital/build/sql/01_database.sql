/* =======================================================================
   Zava Hospital – Step 1: Create Database (SQL Server 2025 + NVIDIA NIM)
   - Drops & recreates the `zavahospital` database (clean rebuild)
   - Enables Accelerated Database Recovery (ADR)
   - Enables Optimized Locking
   - Sets database-scoped configuration, incl. PREVIEW_FEATURES = ON
     (required for CREATE VECTOR INDEX / VECTOR_SEARCH in SQL Server 2025)

   Schemas, tables, RLS, ledger, procs, external model, embeddings, and
   indexes are created in the subsequent numbered scripts (02_schema.sql,
   03_seeding.sql, 04_procs.sql, ...).

   Run against:  master
   ======================================================================= */

SET NOCOUNT ON;
GO

USE master;
GO

IF EXISTS (SELECT 1 FROM sys.databases WHERE name = N'zavahospital')
    ALTER DATABASE zavahospital SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
GO

DROP DATABASE IF EXISTS zavahospital;
GO

CREATE DATABASE zavahospital;
GO

ALTER DATABASE zavahospital SET ACCELERATED_DATABASE_RECOVERY = ON;
ALTER DATABASE zavahospital SET OPTIMIZED_LOCKING = ON;
GO

USE zavahospital;
GO

/* =========================
   Database scoped settings
   ========================= */
ALTER DATABASE SCOPED CONFIGURATION SET PARAMETER_SNIFFING = ON;
ALTER DATABASE SCOPED CONFIGURATION SET IDENTITY_CACHE = ON;
ALTER DATABASE SCOPED CONFIGURATION SET VERBOSE_TRUNCATION_WARNINGS = ON;
ALTER DATABASE SCOPED CONFIGURATION SET PREVIEW_FEATURES = ON;
GO
