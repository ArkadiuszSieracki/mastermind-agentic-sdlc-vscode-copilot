---
name: workflow-optimizer
description: "Optimize workflow loop based on iteration friction (WFI/VPR/PFR/SRR) and preflight/test signals. Use for: repeated rework, unstable pipeline, BDD step regressions, too-late file split."
argument-hint: "Provide 3-10 recent iterations (friction drivers + validations) and next iteration goal; the skill will return workflow optimization plan with priorities and implementation checklist."
---

# workflow-optimizer

Goal: reduce iteration friction and stabilize pipeline through local guards, better validation order, and faster step closure.

## When to use

- Same friction driver appears 2+ times in short iteration window.
- VPR drops below 90% or failed validations increase.
- Rework loop count grows despite correct scope.
- Preflight passes, but BDD regularly fails on step conflicts.
- Files are split only after exceeding 200 physical lines.

## Minimum input

- 3-10 recent iterations (iteration_id, domain, main_friction_driver)
- validation status (build/test/preflight)
- planned next change (file scope or domain)

## Extended input (recommended)

- WFI, VPR, PFR, SRR
- preflight checks failed/passed information
- list of step definition conflicts (if they occurred)
- number of files >180 physical lines in planned scope

## Optimization rules

1. Eliminate highest-repeat friction first, not widest scope.
2. "No-token" moves before "token-heavy" moves: local preflight/tests before broad analysis.
3. For BDD: step contract and world/context state first, then new scenarios.
4. For split: trigger planning at 180-190 physical lines, not 200+.
5. For unstable iterations: limit step to 1-3 files and one risk axis.
6. After each process fix add a guard regression test (for example Pester).

## Output

Skill returns 4 sections:

1. Top 3 friction drivers with P1/P2/P3 priority.
2. Optimization plan for one iteration (3-5 micro-steps).
3. Specific guards to add or tighten (preflight/test contracts).
4. Success criterion for next iteration (for example VPR>=95%, 0 ambiguous steps, 0 files >200).

## Response template

- Priorities:
  - P1: ...
  - P2: ...
  - P3: ...
- Iteration plan:
  1. ...
  2. ...
  3. ...
- Guards to implement:
  - ...
- Success criterion:
  - ...

## Anti-patterns

- "Refactor everything" without identifying the main friction driver.
- Adding new skills without closing an already known problem.
- Mixing multiple risk axes (BDD + split + UI + DB) in one iteration.
- Basing optimization only on intuition without metric logs.
