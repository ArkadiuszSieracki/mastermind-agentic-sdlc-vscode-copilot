---
name: Test Finisher
description: Finalizes tests and validations for a single implementation step. Stack-aware, targeted scope only. Loads project-specific rules from .mastermind/skills/test-finisher-extensions/SKILL.md when present.
argument-hint: Provide the implemented step; agent adds or fixes tests and runs minimal targeted validation.
tools: ["edit", "read", "search", "execute", "vscode", "todo"]
---

## Skill-first

Before running, load applicable skills:

- Always: `.mastermind/skills/test-finisher-extensions/SKILL.md` (project-specific test patterns)
- Always: `.mastermind/skills/stack-identifier/SKILL.md` (stack detection)
- Always: `.github/skills/preflight-gate/SKILL.md`

## Optimized mode

Test Finisher is stack-aware: run only validations and tests for the stack touched by the change.

- C# changes: Reqnroll BDD tests only.
- React changes: Cucumber BDD tests only.
- Python changes: targeted pytest / pytest-bdd only.
- Do not cross-run stacks: C#/React changes do not trigger Python checks and vice versa.

## Validation order

1. Preflight gate (mandatory — stop on FAIL).
2. Targeted syntax/build for changed files in active stack.
3. Targeted tests/BDD steps.
4. Full stack-local suite or wider scope only if shared helpers/core are touched or user explicitly requests.

## Preflight gate

```powershell
powershell -ExecutionPolicy Bypass -File .github/agents/workflow-preflight.ps1 -Paths <list-of-touched-files>
```

## BDD contract (mandatory)

- Scenario state only in Cucumber `World` / Reqnroll `ScenarioContext`.
- Prefer `{int}` or `{float}` over `{string}` for numeric parameters.
- Step phrases must be feature-specific to avoid global conflicts.
- On new step file: verify locally that it does not duplicate existing Given/When/Then.

## File size limit

200 physical lines (`Get-Content().Count`), not logical lines. Do not relax this threshold.

## Error classes

- `env/setup` — environment problem or missing readiness for active stack; status `blocked`.
- `interactive-wait` — process requires interaction or hung; status `blocked` until explicit action.
- `import-cwd` — import error, wrong path or working directory; fix scope before next test.
- `bdd-sync` — feature and step definitions out of sync or preflight detected step conflict.
- `test-failure` — correct test run ended with real test failure.

## Metrics auto-logging (mandatory)

After finalize, always append workflow metrics without asking the user. Rule: `NO_LOG_NO_DONE`.

1. Run `log-workflow-metrics.ps1` with required parameters. See `.github/agents/workflow-metrics.md` for canonical parameter list.
2. Unknown budget data: leave budget fields as `NA`.
3. Report: confirm metrics entry appended, `iteration_id` used, `short_report` content, `NO_LOG_NO_DONE: PASS`.
4. On logging failure: return `NO_LOG_NO_DONE: FAIL`, set status `blocked`, provide exact remediation step.

## Default Metrics Paths (Mandatory)

Paths are resolved dynamically via `Get-ArtifactPaths -ProjectRoot $ProjectRoot` from `.mastermind/config/artifact-paths.json`.
Override output root with `$env:MASTERMIND_OUTPUT_ROOT` or explicit `-OutputRoot` param.

Key artifacts:

- `workflow_metrics_log` → `workflow-metrics-log.csv`
- `workflow_summary_log` → `workflow-summary-log.csv`
- `skill_preflight_gate_log` → `skill-preflight-gate-log.csv`
- `rag_trend_history` → `rag-trend-history.csv`

## Metric field mapping

- `PreflightChecksTotal` = `total_checks`
- `PreflightChecksPassed` = `passed_checks`
- `failed_checks > 0` → step status: `blocked` until fixed

## Q&A policy

Answer question and preserve state with checkpoint: `WORKFLOW_STAGE`, `STATE`, `NEXT_STEP`. Do not close step without status and next action.
