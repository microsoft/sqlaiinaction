/* =======================================================================
   ZavaClinIQ Demo — Call AI Agent Care Plan
   SQL Server 2025 + Foundry Local (phi-4)

   Drives the full RAG pipeline:
     prompt → vector search → grounded chat → structured care plan → ledger

   Patient: Art Vandelay (PT-000182)
     60 y/o M, BP 186/112 (hypertensive emergency), HR 102, SpO2 95% RA
     PMH: hypertension, migraine with aura
     Allergies: penicillin

   Expected runtime: ~60–105 s (Phi-4 chat completion + ledger insert).

   ** EXECUTE THIS SCRIPT LIVE **
   ======================================================================= */
USE zavacliniq;
GO

DECLARE @raw  JSON,
        @plan JSON;

DECLARE @patient NVARCHAR(MAX) = N'{
  "age": 60,
  "sex": "M",
  "weight_kg": 97,
  "vitals":   { "bp": "186/112", "hr": 102, "rr": 20, "spo2": "95% RA", "temp_c": 37.0 },
  "allergies":     ["penicillin"],
  "comorbidities": ["hypertension", "migraine with aura"],
  "medications":   ["HCTZ 12.5 mg qd"]
}';

EXEC care.usp_ai_agent_care_plan
     @prompt        = N'Bad migraine, blurry vision',
     @patient_json  = @patient,
     @patient_id    = N'PT-000182',
     @topk          = 5,
     @raw_response  = @raw  OUTPUT,
     @careplan_json = @plan OUTPUT;

-- Show HTTP status, raw response wrapper, and the extracted care plan JSON
SELECT JSON_VALUE(@raw, '$.response.status.http.code') AS HttpCode,
       @raw  AS RawResponse,
       @plan AS CarePlanJson;

-- Verify the immutable ledger picked up the run
SELECT TOP (5) CarePlanId, PatientId, Prompt, HttpStatus, CreatedUtc
FROM care.CarePlanLedger
ORDER BY CarePlanId DESC;
GO
