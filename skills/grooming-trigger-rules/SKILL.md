---
name: grooming-trigger-rules
description: "Auto-trigger grooming based on complexity and risk signals, with strict micro-change skip criteria."
---

## Quick Reference

- Trigger grooming automatically when complexity exceeds micro-change limits.
- Use risk signals to force decomposition before implementation.
- Skip grooming only for verified micro-changes with low blast radius.
- Document trigger or skip reason explicitly.

## Rules

- Auto-trigger grooming when any of the following is true:
  - more than 3 files are expected to change
  - more than one domain or layer is touched
  - API contract, schema, or shared model may change
  - uncertainty requires exploratory edits or iterative trial-and-error
- Treat these as high-risk signals that require grooming:
  - unclear acceptance criteria
  - hidden dependencies or unknown side effects
  - repeated regressions in nearby code
  - missing or unstable tests for impacted paths
- Skip grooming only if all micro-change conditions are met:
  - one clear objective with deterministic implementation
  - up to 2 files, same domain, no public contract changes
  - no new dependencies, migrations, or config changes
  - direct targeted test exists and is runnable
- If any skip condition fails during execution, stop and re-enter grooming flow.
