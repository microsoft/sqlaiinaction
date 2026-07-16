# SSMS GitHub Copilot Prompts – ZavaClinIQ

Use these prompts in SSMS GitHub Copilot Chat (with the `zavacliniq`
database in context) to demonstrate semantic search and AI care-plan
generation. They are written from a clinician's perspective — no vector
or LLM jargon required.

---

## Prompt 1 – Search clinical evidence

> In the `zavacliniq` database, I want to find clinical evidence
> (SOPs, protocols, symptom playbooks, allergy cross-references)
> that's most relevant to *"Bad migraine, blurry vision"* — even if
> the documents don't use those exact words. Show me the top 5
> matches with the document title, document type, and the matching
> passage of text from the document.

---

## Prompt 2 – Generate a care plan

> Using the `zavacliniq` database, draft a provisional care plan
> for patient **PT-000182** (Art Vandelay — 60 y/o M, BP 186/112,
> HR 102, allergic to penicillin, history of hypertension and migraine
> with aura) who is presenting with *"Bad migraine, blurry vision"*.
> Use the clinical evidence in `content.Chunk` to ground the plan.
> Return the assessment, contraindications, medications (name, dose,
> route), and follow-up as JSON, and persist the plan to the audit
> ledger.
