---
name: workflow-metrics-telemetry
description: "Logging and interpretation of workflow metrics. Use for: finalize, friction analysis, iteration trends."
argument-hint: "Provide iteration_id, metric data, and decision context; the skill will prepare logger parameters and result interpretation."
---

# workflow-metrics-telemetry

Goal: repeatable, comparable metric logs for each iteration.

## When to use

- After iteration finalize (mandatory)
- During friction growth analysis
- During premium cost audit
- During skill effectiveness analysis

## Minimum input

- iteration_id
- domain
- completed_tasks
- passed/failed validations
- main friction driver
- next improvement

## Rules

1. Without budget data do not guess — use NA.
2. For skills keep map format `skill:count|skill2:count2`.
3. If no skill rejections were recorded, set `skills_rejected_total=0` and `skills_rejected_map=NA`.
4. Runner-first pattern: target command should run inside ScriptBlockText (try/catch/finally + summary) via `invoke-isolated-powershell.ps1`.

Load project-specific metric schema and logger script from `.mastermind/skills/workflow-metrics-telemetry-extensions/SKILL.md`.
