---
name: finalize-rag-guard
description: "Finalize guard for review, verification, anchoring, and metrics, including RAG/skills change branch."
---

## Quick Reference

- Finalize includes review, build-test validation, anchoring, and metrics logging.
- Evidence must be grounded in current files and command results.
- For changes in rag or skills, run the project RAG build script then the project RAG validate script.
- Final output must include status, risks, and next-step signal.

## Rules

- Review gate: verify scope completion, regressions, and unresolved risks before finalize.
- Build-test gate: run required build and targeted tests for touched areas; no silent skip.
- Anchoring gate: claims must be anchored to actual repository artifacts or execution evidence.
- Metrics gate: record finalize metrics with pass/fail outcomes and notable friction signals.
- If changes touch rag or skills paths, execute this branch in order:
  - run project RAG build script
  - run project RAG validate script
- If RAG branch fails, finalize is blocked until quality checks pass.
- Finalize report must state: completion status, validation summary, residual risk, and recommended next action.
