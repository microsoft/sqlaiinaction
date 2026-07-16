/* ============================================================================
   ZavaClinIQ – Step 0: Prerequisites

   Enable REST calls from T-SQL (sp_invoke_external_rest_endpoint) and note the
   HTTPS requirement. Docs:
   https://learn.microsoft.com/sql/relational-databases/system-stored-procedures/sp-invoke-external-rest-endpoint-transact-sql
   (SQL Server 2025 / Azure SQL / MI / SQL DB in Fabric)                         -- © Microsoft Docs

   Run against:  master
============================================================================ */

EXEC sp_configure 'show advanced options', 1;
RECONFIGURE;

EXEC sp_configure 'external rest endpoint enabled', 1;
RECONFIGURE;

/*
  IMPORTANT:
  - sp_invoke_external_rest_endpoint requires HTTPS with a certificate trusted by the OS.
  - Foundry Local serves models over HTTP; use a Caddy HTTPS reverse proxy in front:
      https://localhost:8444  →  Foundry Local embeddings  (daemon 127.0.0.1:5273)
      https://localhost:8445  →  Foundry Local chat        (daemon 127.0.0.1:5273)
  - Import Caddy's root CA into the SQL host's trust store and restart SQL Server.
    Caddy root cert location: %APPDATA%\Caddy\pki\authorities\local\root.crt
*/