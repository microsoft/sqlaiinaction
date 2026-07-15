# DiskANN Vector Index Version Comparison

| Feature | v1 (non-quantized) | v3 (quantized) |
|---|---|---|
| **Search syntax** | `VECTOR_SEARCH(... TOP_N=N)` | `TOP (N) WITH APPROXIMATE ... ORDER BY VECTOR_DISTANCE()` |
| **Graph traversal distance** | Full-precision vectors | 8-bit quantized vectors (fast) |
| **Reranking** | None | Yes — fetches K × multiplier candidates, reranks with full-precision `VECTOR_DISTANCE` |
| **Internal tables** | Edge table only | Edge table + quantization table + pivot table + watermark table |
| **DML support** | No (rebuild required) | Yes (background propagation) |
| **Execution plan** | `Vector Index Seek` (IndexKind=DiskANN) | Same — quantization is hidden |
| **XEvent** | `vector_search_usage` with m_value=0 | `vector_search_usage` with m_value=rerank multiplier |
