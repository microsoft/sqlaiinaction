# Demo 3 — Backlog: Vector Feature Additions

> **Status:** Waiting on feature availability  
> **Last updated:** 2026-02-27

---

## 1. ~~Vector Column Updates (DML on Vector-Indexed Tables)~~ ✅ COMPLETE

**Status:** DML on vector-indexed tables is supported. Already demonstrating INSERTs with vector indexes in place (vector_index_bench loads 1M rows via INSERT). No additional demo work needed.

---

## 2. ~~Enhanced Post-Filtering for Vector Indexes~~ ✅ COMPLETE

**Status:** Already demonstrated in `06-legacy-vs-approximate.sql`. Shows Legacy CTE post-filtering vs WITH APPROXIMATE with intent narrative explaining why filtering during DiskANN traversal matters. No additional work needed.

---

## 4. ~~TOP_APPROXIMATE Syntax for Vector Search~~ ✅ COMPLETE

**Status:** `TOP (N) WITH APPROXIMATE` is already used throughout the demo scripts (03, 04, 05, 06, 09). The legacy-vs-approximate comparison in `06-legacy-vs-approximate.sql` directly demonstrates the benefit. No separate script needed.

---

## 5. ~~Vector Index Quantization Improvements~~ ✅ COMPLETE

**Status:** Full benchmark infrastructure built in `vector_index_bench/`. Tested at 100, 10K, 100K, and 1M rows comparing OLD (no quantization) vs NEW (with quantization) builds. Results: 1.3x faster index build with quantization at 1M rows (18 min vs 13.8 min at MAXDOP=32). HTML Chart.js dashboards generated. MAXDOP support added to CREATE VECTOR INDEX WITH clause.

---

## 6. ~~HTML Viewer Font Size Optimization~~ ✅ COMPLETE

**Status:** Reduced font sizes, padding, and element sizes across both HTML templates (steps 05 and 06) in `run-demo3.ps1`. Key changes: body 13px, tables 11px, stat numbers 20px (was 28px), tighter padding throughout. Narrative max-width reduced to 400px. Should fit comfortably at 1080p projection.

---

## 7. Interactive Loan Search & AI Scoring Demo Page — DEFERRED

**Status:** Deferred. Will be incorporated into the overall web page as part of Demo 2 later.

---

## Notes

- Track Azure SQL Database release announcements for GA/preview availability
- All three features would run on the **Analytics named replica** (80–128 vCores) — no primary impact
- Quantization is the highest-value addition for the "scale" narrative (12M+ embeddings)
