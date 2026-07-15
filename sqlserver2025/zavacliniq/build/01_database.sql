/* ============================================================================
   ZavaClinIQ – Step 1: Create Database
   - Drops & recreates `zavacliniq`
   - Enables Accelerated Database Recovery (ADR)
   - Enables Optimized Locking
   - Turns on PREVIEW_FEATURES (required for VECTOR INDEX)

   Tables, roles, external model, seed data, and procs are created in
   subsequent scripts (02_schema.sql, 03_seeddata.sql, 04_ai_model.sql, ...).

   Run against:  master
============================================================================ */

USE master;
GO

IF EXISTS (SELECT 1 FROM sys.databases WHERE name = N'zavacliniq')
    ALTER DATABASE zavacliniq SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
GO

DROP DATABASE IF EXISTS zavacliniq;
GO

CREATE DATABASE zavacliniq;
GO

ALTER DATABASE [zavacliniq] SET ACCELERATED_DATABASE_RECOVERY = ON;
GO

ALTER DATABASE [zavacliniq] SET OPTIMIZED_LOCKING = ON;
GO

USE zavacliniq;
GO

-- Required for CREATE VECTOR INDEX
ALTER DATABASE SCOPED CONFIGURATION SET PREVIEW_FEATURES = ON;
GO
