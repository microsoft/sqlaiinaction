/* =======================================================================
   ZavaClinIQ Demo — Call Clinical Evidence Vector Search
   SQL Server 2025 + Foundry Local

   Asks the knowledge base a plain-English clinical question and gets
   back the most relevant evidence chunks (SOPs, protocols, allergy
   cross-refs, symptom playbooks, …) ranked by cosine similarity.

   ** EXECUTE THIS SCRIPT LIVE **
   ======================================================================= */
USE zavacliniq;
GO

EXEC content.SearchChunksByPrompt_Vector
     @Prompt         = N'Bad migraine, blurry vision',
     @TopK           = 5,
     @min_similarity = 0.3;
GO
