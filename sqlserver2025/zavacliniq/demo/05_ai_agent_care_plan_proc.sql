/* =======================================================================
   ZavaClinIQ Demo — AI Agent Care Plan Procedure
   SQL Server 2025 + Foundry Local (phi-4)

   RAG pipeline as a single stored procedure:

     STEP 0  Auto-detect the loaded Phi-4 variant (machine-specific)
     STEP 1  Vector search → top-K clinical evidence chunks
     STEP 2  Build prompts (system rules + patient JSON + evidence)
     STEP 3  Build OpenAI chat-completions payload (JSON_OBJECT/JSON_ARRAY)
     STEP 4  sp_invoke_external_rest_endpoint → Foundry Local /v1/chat
     STEP 5  Parse the LLM response, extract care_plan JSON,
             persist to the append-only care.CarePlanLedger

   Why this matters:
     • Everything stays on the edge device — no cloud, no PHI exfil.
     • Foundry Local Phi-4 is auto-detected so the proc is portable
       across machines (CPU / CUDA / TensorRT-RTX variants).
     • CarePlanLedger uses LEDGER = ON (APPEND_ONLY = ON) for
       immutable audit trail of every AI-generated care plan.

   ** FOR DEMONSTRATION – do not execute (already deployed) **
   ======================================================================= */
USE zavacliniq;
GO

CREATE OR ALTER PROCEDURE care.usp_ai_agent_care_plan
    @prompt         NVARCHAR(MAX),   -- free-text complaint / question
    @patient_json   JSON,            -- patient context (vitals, allergies, …)
    @patient_id     NVARCHAR(64),    -- patient identifier for ledger row
    @topk           INT          = 5,
    @raw_response   JSON OUTPUT,     -- full REST wrapper (audit)
    @careplan_json  JSON OUTPUT      -- extracted care_plan object
AS
BEGIN
    SET NOCOUNT ON;

    /* Configuration --------------------------------------------------- */
    DECLARE @CHAT_URL        NVARCHAR(4000) = N'https://localhost:8445/v1/chat/completions';
    DECLARE @MODELS_URL      NVARCHAR(4000) = N'https://localhost:8445/v1/models';
    DECLARE @timeout_seconds INT            = 230;  -- max allowed by sp_invoke_external_rest_endpoint

    /* STEP 0: Auto-detect the loaded Phi-4 variant -------------------- */
    DECLARE @MODEL NVARCHAR(200);
    DECLARE @models_resp NVARCHAR(MAX);

    EXEC sys.sp_invoke_external_rest_endpoint
         @url      = @MODELS_URL,
         @method   = 'GET',
         @timeout  = 10,
         @response = @models_resp OUTPUT;

    SELECT @MODEL = JSON_VALUE(value, '$.id')
    FROM OPENJSON(@models_resp, '$.result.data')
    WHERE JSON_VALUE(value, '$.id') LIKE 'Phi-4%';

    IF @MODEL IS NULL
    BEGIN
        RAISERROR('No Phi-4 model loaded. Run: foundry model load phi-4', 16, 1);
        RETURN;
    END

    /* STEP 1: Vector search → top-K clinical evidence ---------------- */
    IF OBJECT_ID('tempdb..#rag_topk') IS NOT NULL DROP TABLE #rag_topk;
    CREATE TABLE #rag_topk (
        Title     NVARCHAR(400),
        DocType   NVARCHAR(50),
        ChunkText NVARCHAR(MAX),
        Score     FLOAT
    );

    INSERT INTO #rag_topk (Title, DocType, ChunkText, Score)
    EXEC content.SearchChunksByPrompt_Vector
         @Prompt = @prompt,
         @TopK   = @topk;

    /* STEP 2: Build system + user prompts ---------------------------- */
    DECLARE @patient_json_text NVARCHAR(MAX) =
        CONVERT(NVARCHAR(MAX), JSON_QUERY(@patient_json, '$'));

    DECLARE @evidence NVARCHAR(MAX) =
    (
        SELECT STRING_AGG(
                 CONCAT('• [', ISNULL(DocType,'?'), '] ', Title, ': ', LEFT(ChunkText, 500)),
                 CHAR(10)
               ) WITHIN GROUP (ORDER BY Score)
        FROM #rag_topk
    );

    DECLARE @system_prompt NVARCHAR(MAX) =
N'Draft a provisional care plan for clinician review. Rules:
1) Name specific drugs with doses (e.g. nicardipine 5 mg/h IV).
2) Check allergies and flag contraindications.
3) Include BP reduction targets when relevant (e.g. reduce MAP ≤25% in first hour).
4) Address all abnormal vitals (SpO2, temp, HR).
5) Address symptom relief (pain, nausea).
Use only provided context and evidence. Return STRICT JSON, no extra prose.';

    DECLARE @user_prompt NVARCHAR(MAX) = CONCAT(
        N'Complaint: ', ISNULL(@prompt, N''), CHAR(10),
        N'Patient: ',   ISNULL(@patient_json_text, N'{}'), CHAR(10),
        N'Evidence: ',  ISNULL(@evidence, N'none'), CHAR(10),
        N'Return JSON: {"care_plan":{"assessment":[string],"contraindications":[string],',
        N'"medications":[{"name":string,"dose":string,"route":string}],"follow_up":string}}'
    );

    /* STEP 3: Build OpenAI chat-completions payload ------------------ */
    DECLARE @payload NVARCHAR(MAX) = JSON_OBJECT(
        'model':       @MODEL,
        'messages':    JSON_ARRAY(
                         JSON_OBJECT('role':'system','content':@system_prompt),
                         JSON_OBJECT('role':'user',  'content':@user_prompt)
                       ),
        'max_tokens':  1536,
        'temperature': 0.3
    );

    DECLARE @headers NVARCHAR(MAX) = N'{"Content-Type":"application/json","Accept":"application/json"}';

    /* STEP 4: Call Foundry Local Phi-4 ------------------------------- */
    DECLARE @resp NVARCHAR(MAX);

    EXEC sys.sp_invoke_external_rest_endpoint
         @url      = @CHAT_URL,
         @method   = 'POST',
         @headers  = @headers,
         @payload  = @payload,
         @timeout  = @timeout_seconds,
         @response = @resp OUTPUT;

    SET @raw_response = TRY_CAST(@resp AS JSON);

    DECLARE @http_code INT =
        TRY_CONVERT(INT, JSON_VALUE(@raw_response, '$.response.status.http.code'));

    /* STEP 5: Extract care_plan JSON & persist to append-only ledger -- */
    DECLARE @body_text NVARCHAR(MAX) =
        CONVERT(NVARCHAR(MAX), JSON_QUERY(@raw_response, '$.result'));

    -- Use OPENJSON WITH NVARCHAR(MAX) to avoid 4k truncation
    DECLARE @assistant_txt NVARCHAR(MAX);
    SELECT @assistant_txt = content
    FROM OPENJSON(@body_text)
    WITH (content NVARCHAR(MAX) '$.choices[0].message.content');

    IF @assistant_txt LIKE '%```%'
    BEGIN
        SET @assistant_txt = REPLACE(@assistant_txt, '```json', '');
        SET @assistant_txt = REPLACE(@assistant_txt, '```',     '');
    END

    SET @careplan_json = TRY_CAST(JSON_QUERY(@assistant_txt, '$.care_plan') AS JSON);

    DECLARE @evidence_json_text NVARCHAR(MAX) =
    (
        SELECT Title, DocType, Score, ChunkPreview = LEFT(ChunkText, 400)
        FROM #rag_topk
        ORDER BY Score
        FOR JSON PATH
    );

    INSERT INTO care.CarePlanLedger
        (PatientId, Prompt, PatientJson, PlanJson, EvidenceJson,
         Model, InferenceUrl, HttpStatus, RawResponse)
    SELECT
        @patient_id,
        @prompt,
        CONVERT(NVARCHAR(MAX), JSON_QUERY(@patient_json,  '$')),
        CONVERT(NVARCHAR(MAX), JSON_QUERY(@careplan_json, '$')),
        @evidence_json_text,
        @MODEL,
        @CHAT_URL,
        @http_code,
        @resp;

    -- Return provenance rows so callers can show what evidence was used
    SELECT Title, DocType, ChunkText, Score
    FROM #rag_topk
    ORDER BY Score;
END
GO
