Query:
“Patient reports severe headache, blurred vision, BP 180/110 mmHg.”
Matching chunks:

“Hypertensive emergency: initiate IV labetalol; monitor BP every 5 minutes; prepare ICU transfer.”
“Neurological symptoms with high BP: rule out intracranial bleed before aggressive BP lowering.”

Symptom query examples to type into your UI (turn into embeddings):

“Crushing chest pain to left arm, HR 110” → retrieves Chest Pain chunks.
“Worst headache ever, blurry vision, BP 180/110” → retrieves Headache + Neuro chunks.
“Cough, fever, O₂ 90%” → retrieves Cough with Low SpO₂ chunks.
“Prior contrast allergy—need CT today” → retrieves Premedication chunks.



After embeddings are inserted, demo both:

Exact k‑NN via content.usp_SemanticSearch_Exact (fast with filters).
ANN path via content.usp_SemanticSearch_ANN (enable vector index when ready).