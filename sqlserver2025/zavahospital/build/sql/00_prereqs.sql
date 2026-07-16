/* ============================================================================
   PREREQS: Enable REST calls from T-SQL for NVIDIA NIM on AKS.

   sp_invoke_external_rest_endpoint docs:
   https://learn.microsoft.com/sql/relational-databases/system-stored-procedures/sp-invoke-external-rest-endpoint-transact-sql
   (SQL Server 2025 / Azure SQL / MI)

   Run against:  master  (server-level configuration)
============================================================================ */

EXEC sp_configure 'show advanced options', 1;
RECONFIGURE;

EXEC sp_configure 'external rest endpoint enabled', 1;
RECONFIGURE;

/*
  IMPORTANT:
  - The EXTERNAL MODEL (05_ai_model.sql) and the clinical-recommendation proc
    (10_clinical_recommendation.sql) call NVIDIA NIM on AKS over HTTPS via
    AI_GENERATE_EMBEDDINGS / sp_invoke_external_rest_endpoint.
  - sp_invoke_external_rest_endpoint requires HTTPS with a certificate trusted
    by the SQL Server host OS.
  - The AKS ingress uses a self-signed cert (CN=nim-aks.local). Import it into
    the SQL host's Trusted Root store and restart SQL Server:
      https://nim-aks.local/v1/embeddings        ->  NIM embeddings (nv-embedqa-e5-v5-query)
      https://nim-aks.local/v1/chat/completions   ->  NIM chat       (llama-3.2-3b-instruct)
    See build/nvidianim/ for AKS deployment + cert export (k8s/tls.cer).
*/
