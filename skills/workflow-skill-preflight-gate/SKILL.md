---
name: workflow-skill-preflight-gate
description: "Deterministic gate after finalize: evaluate whether to create a new skill and/or a dedicated preflight script based on friction signals and validation results."
argument-hint: "Provide iteration_id, domain, main_friction_driver and validation/preflight signals; skill returns recommendation create-skill/create-preflight-script/create-both/none."
---

# workflow-skill-preflight-gate

Goal: after each iteration, deterministically assess whether the problem requires a new skill and/or a new preflight guard.

## When to run

- At the end of finalize, after RAG refresh.
- When the same friction driver recurs across multiple iterations.
- When failed validations increase or preflight has unmet checks.

## How to interpret the result

- `gate_status=pass`: no signals for a new skill/preflight, `next_action=none`.
- `gate_status=warn`: a process recommendation exists and should be planned.
- `next_action=create-skill`: friction is repeatable for a known driver.
- `next_action=create-preflight-script`: problem is primarily validation/preflight checks.
- `next_action=create-both`: repeatable friction combined with validation signals.
- `confidence`: low/medium/high depending on the number of concurrent signals.

## What to create based on the recommendation

1. For `create-skill`: create a new folder `.github/skills/<suggested_skill_id>/SKILL.md` with a clear use-case, input, and output.
2. For `create-preflight-script`: create `.github/agents/preflight/preflight-<suggested_skill_id>.ps1` and a Pester test.
3. For `create-both`: add skill and preflight together, plus an integration test finalize/log-workflow.
4. Append the result and decision to logs so subsequent iterations have historical data.
