/* ============================================================================
   ZavaClinIQ – Step 8: RAG Care-Plan Agent Procedure

   Create care.usp_ai_agent_care_plan — vector search for evidence, assemble the
   prompt, call the Phi-4 chat model on Foundry Local (auto-detects the loaded
   variant), parse the JSON care plan, and append to care.CarePlanLedger.

   Run against:  zavacliniq
============================================================================ */
CREATE OR ALTER PROCEDURE care.usp_ai_agent_care_plan
  @prompt         NVARCHAR(MAX),   -- free text query from user
  @patient_json   JSON,            -- patient context as native JSON
  @patient_id     NVARCHAR(64),    -- patient identifier for ledger
  @topk           INT           = 5,
  @raw_response   JSON OUTPUT,     -- REST wrapper as JSON (native)
  @careplan_json  JSON OUTPUT      -- extracted care plan (native)
AS
BEGIN
  SET NOCOUNT ON;

  /* =========================
     Configuration
  ========================= */
  DECLARE @CHAT_URL NVARCHAR(4000)        = N'https://localhost:8445/v1/chat/completions';
  DECLARE @MODELS_URL NVARCHAR(4000)      = N'https://localhost:8445/v1/models';
  DECLARE @timeout_seconds INT            = 230;  -- max allowed by sp_invoke_external_rest_endpoint

  /* Auto-detect the loaded Phi-4 variant (machine-specific) */
  DECLARE @MODEL NVARCHAR(200);
  DECLARE @models_resp NVARCHAR(MAX);
  DECLARE @models_rc INT;

  EXEC @models_rc = sys.sp_invoke_external_rest_endpoint
      @url      = @MODELS_URL,
      @method   = 'GET',
      @timeout  = 10,
      @response = @models_resp OUTPUT;

  SELECT @MODEL = JSON_VALUE(value, '$.id')
  FROM OPENJSON(@models_resp, '$.result.data')
  WHERE JSON_VALUE(value, '$.id') LIKE 'Phi-4%';

  IF @MODEL IS NULL
  BEGIN
      RAISERROR('No Phi-4 model found loaded in Foundry Local service. Run: foundry model load phi-4', 16, 1);
      RETURN;
  END

  /* ============================================================
     STEP 0: Normalize patient JSON (keep as native JSON)
  ============================================================ */
  IF @patient_json IS NULL
      SET @patient_json = TRY_CAST(N'{}' AS JSON);

  /* ============================================================
     STEP 1: VECTOR SEARCH (kept as-is; returns text evidence)
  ============================================================ */
  IF OBJECT_ID('tempdb..#search_out') IS NOT NULL DROP TABLE #search_out;
  CREATE TABLE #search_out
  (
    Title     NVARCHAR(400),
    DocType   NVARCHAR(50),
    ChunkText NVARCHAR(MAX),
    distance  FLOAT
  );

  INSERT INTO #search_out (Title, DocType, ChunkText, distance)
  EXEC content.SearchChunksByPrompt_Vector
       @Prompt = @prompt,
       @TopK   = @topk;

  IF OBJECT_ID('tempdb..#rag_topk') IS NOT NULL DROP TABLE #rag_topk;
  CREATE TABLE #rag_topk
  (
    Title     NVARCHAR(400),
    DocType   NVARCHAR(50),
    ChunkText NVARCHAR(MAX),
    Score     FLOAT
  );

  INSERT INTO #rag_topk (Title, DocType, ChunkText, Score)
  SELECT TOP (@topk)
         Title, DocType, ChunkText, distance
  FROM #search_out
  ORDER BY distance ASC;

  /* ============================================================
     STEP 2: Build prompts (convert JSON -> NVARCHAR for display)
  ============================================================ */
  DECLARE @patient_json_text NVARCHAR(MAX) =
    CONVERT(NVARCHAR(MAX), JSON_QUERY(@patient_json, '$'));  -- canonical textual JSON

  DECLARE @evidence NVARCHAR(MAX) =
  (
    SELECT STRING_AGG(
             CONCAT('• [', ISNULL(DocType,'?'), '] ', Title, ': ', LEFT(ChunkText, 500)),
             CHAR(10)
           ) WITHIN GROUP (ORDER BY Score)
    FROM #rag_topk
  );

  DECLARE @system_prompt NVARCHAR(MAX) =
N'Draft a provisional care plan for clinician review. Rules: 1) Name specific drugs with doses (e.g. nicardipine 5 mg/h IV, labetalol 20 mg IV). 2) Check allergies and flag contraindications. 3) Include BP reduction targets when relevant (e.g. reduce MAP ≤25% in first hour). 4) Address all abnormal vitals (SpO2, temp, HR). 5) Address symptom relief (pain, nausea). Use only provided context and evidence. Return STRICT JSON matching the schema, no extra prose.';

  DECLARE @user_prompt NVARCHAR(MAX) =
    CONCAT(
      N'Complaint: ', ISNULL(@prompt, N''), CHAR(10),
      N'Patient: ', ISNULL(@patient_json_text, N'{}'), CHAR(10),
      N'Evidence: ', ISNULL(@evidence, N'none'), CHAR(10),
      N'Return JSON: {"care_plan":{"assessment":[string],"contraindications":[string],"medications":[{"name":string,"dose":string,"route":string}],"follow_up":string}}'
    );

  /* ============================================================
     STEP 3: Build REST payload with JSON_OBJECT/JSON_ARRAY
              (OpenAI chat completions format for Foundry Local)
  ============================================================ */
  DECLARE @payload NVARCHAR(MAX) =
    JSON_OBJECT(
      'model':       @MODEL,
      'messages':    JSON_ARRAY(
                       JSON_OBJECT('role':'system','content':@system_prompt),
                       JSON_OBJECT('role':'user',  'content':@user_prompt)
                     ),
      'max_tokens':  1536,
      'temperature': 0.3
    );

  DECLARE @headers NVARCHAR(MAX) = N'{"Content-Type":"application/json","Accept":"application/json"}';

  /* ============================================================
     STEP 4: Call Foundry Local; parse wrapper and extract care_plan
       NOTE: Use OPENJSON WITH NVARCHAR(MAX) (NOT JSON_VALUE)
             to avoid 4k truncation of long strings.
  ============================================================ */
  DECLARE @resp NVARCHAR(MAX);
  DECLARE @rc INT;

  EXEC @rc = sys.sp_invoke_external_rest_endpoint
      @url      = @CHAT_URL,
      @method   = 'POST',
      @headers  = @headers,
      @payload  = @payload,
      @timeout  = @timeout_seconds,
      @response = @resp OUTPUT;

  -- Promote wrapper to native JSON
  SET @raw_response = TRY_CAST(@resp AS JSON);

  -- HTTP code (short scalar -> JSON_VALUE ok)
  DECLARE @http_code INT =
    TRY_CONVERT(INT, JSON_VALUE(@raw_response, '$.response.status.http.code'));

  -- Extract result body as text
  DECLARE @body_text NVARCHAR(MAX) =
    CONVERT(NVARCHAR(MAX), JSON_QUERY(@raw_response, '$.result'));

  -- Extract the LONG message.content safely (no 4k cap)
  -- OpenAI format: $.choices[0].message.content
  DECLARE @assistant_txt NVARCHAR(MAX);

  SELECT @assistant_txt = content
  FROM OPENJSON(@body_text)
  WITH (content NVARCHAR(MAX) '$.choices[0].message.content');

  -- Strip markdown fences if present
  IF @assistant_txt LIKE '%```%'
  BEGIN
    SET @assistant_txt = REPLACE(@assistant_txt, '```json', '');
    SET @assistant_txt = REPLACE(@assistant_txt, '```', '');
  END

  -- Parse the care_plan object into native JSON (NULL if not found/invalid)
  SET @careplan_json = TRY_CAST(JSON_QUERY(@assistant_txt, '$.care_plan') AS JSON);

  /* ============================================================
     STEP 5: Persist to NVARCHAR-based ledger (explicit converts)
  ============================================================ */
  DECLARE @evidence_json_text NVARCHAR(MAX) =
  (
    SELECT
      Title,
      DocType,
      Score,
      ChunkPreview = LEFT(ChunkText, 400)
    FROM #rag_topk
    ORDER BY Score
    FOR JSON PATH
  );

  INSERT INTO care.CarePlanLedger
  (
    PatientId,
    Prompt,
    PatientJson,
    PlanJson,
    EvidenceJson,
    Model,
    InferenceUrl,
    HttpStatus,
    RawResponse
  )
  SELECT
    @patient_id,
    @prompt,
    CONVERT(NVARCHAR(MAX), JSON_QUERY(@patient_json,  '$')),  -- JSON -> NVARCHAR
    CONVERT(NVARCHAR(MAX), JSON_QUERY(@careplan_json,'$')),   -- JSON -> NVARCHAR (NULL ok)
    @evidence_json_text,                                      -- already NVARCHAR
    @MODEL,
    @CHAT_URL,
    @http_code,
    @resp;                                                    -- raw NVARCHAR wrapper

  -- Optional: return provenance rows
  SELECT Title, DocType, ChunkText, Score
  FROM #rag_topk
  ORDER BY Score;
END
GO