---
name: report_rag_trend_history
description: Quick report of RAG graph usefulness trends based on snapshot history.
argument-hint: Optionally provide LastN and CompareRowsBack, e.g. LastN=30 CompareRowsBack=7.
agent: Domain Orchestrator
---

Run RAG trend analysis and return a brief change report.

This prompt is deterministic and read-only: only reading/reporting/status/telemetry, no code implementation, no planning/refactoring, and no file changes.

Do not launch Expert Groomer. Execute the specified script directly and return the report.

## Task

1. Run the script:
   pwsh -NoProfile -ExecutionPolicy Bypass -File .github/agents/report-rag-trend-history.ps1 -ProjectRoot . -LastN 30 -CompareRowsBack 7
2. If the user provides LastN or CompareRowsBack, apply those values.
3. Return:
   - latest snapshot
   - reference snapshot
   - delta: avg_usefulness, answer_success_proxy_rate, freshness_hit_rate, decision_grounding_rate, context_waste_ratio, rag_benefit_index
   - brief trend interpretation (improvement/regression/mixed)
4. If history is missing, provide the command to create a snapshot:
   pwsh -NoProfile -ExecutionPolicy Bypass -File .github/agents/record-rag-trend-snapshot.ps1 -ProjectRoot . -Days 7

Requirements:

- Do not hallucinate.
- No changes to other files.
