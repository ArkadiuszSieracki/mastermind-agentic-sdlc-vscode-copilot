# .github — Workflow & Copilot Layer

This folder contains the reusable workflow framework: agents, skills, prompts, and preflight tools.
Project-specific configuration lives in `.mastermind/`.

---

## Quick Start
###Setup
Add it as a subrepo to your project under .github
### Start a workflow session

Open GitHub Copilot Chat and attach the starter prompt:

1. In Copilot Chat click the paperclip icon → **Prompt**
2. Select `.github/prompts/starter-workflow.prompt.md`
3. Write what you want to achieve (1–3 sentences is enough)

Or reference it directly:

```
/starter-workflow Let's add export feature to the recording domain. Done: endpoint + frontend + tests green.
```

### Check RAG trend report

```
/report_rag_trend_history
```

Returns latest RAG quality snapshot and trend deltas. Read-only, no changes.

### Bootstrap a new project

```
/copilot-init
```

Detects stack, builds initial RAG graph, sets up `.mastermind/` layer with project-specific agents and skills.

---

## Prompts

| Prompt | When to use |
|--------|-------------|
| `starter-workflow` | Starting any implementation task |
| `report_rag_trend_history` | Checking RAG quality trends |
| `copilot-init` | Bootstrapping a new project |

---

## Agents

Agents live in `.github/agents/`. Key entrypoints:

| Script | Purpose |
|--------|---------|
| `invoke-isolated-powershell.ps1` | Run any PowerShell in an isolated process (mandatory for all PS execution) |
| `preflight-powershell-instruction.ps1` | Validate a PowerShell instruction before running it |
| `run-pester-batch.ps1` | Run Pester test files (supports `--RunViaExecutor`) |
| `build-rag-graph.ps1` | Rebuild the RAG knowledge graph |
| `validate-rag-quality.ps1` | Validate RAG graph quality gate |
| `log-workflow-metrics.ps1` | Log iteration metrics to CSV |
| `run-finalize.ps1` (in `.mastermind/agents/`) | Run full finalize: RAG + metrics + diagnostics |

---

## Skills

Skills are in `.github/skills/` (reusable) and `.mastermind/skills/` (project-specific).

The active skill map is defined in `.github/copilot-instructions.md` under **SKILL-FIRST POLICY**.

---

## Artifact Paths

All output artifacts (metrics CSVs, RAG graph, docs, diagnostics) are resolved via:

```powershell
. .github/agents/get-artifact-paths.ps1
$paths = Get-ArtifactPaths -ProjectRoot '.'
# $paths['workflow_metrics_log'], $paths['rag_trend_history'], etc.
```

Config: `.mastermind/config/artifact-paths.json`
Override: `$env:MASTERMIND_OUTPUT_ROOT`

---

## PowerShell Execution Contract

Every PowerShell instruction must:
1. Pass preflight: `preflight-powershell-instruction.ps1 -InstructionText <text>`
2. Run via executor: `invoke-isolated-powershell.ps1 -Mode detached -ScriptBlockText <block>`
3. Include `try/catch/finally` with summary fields: `status`, `succeeded`, `message`, `error_type`, `error_message`, `duration_ms`

---

## FSM & Workflow Phases

The workflow FSM is defined in `.mastermind/workflow-fsm.json`.

Phases: **Scope → Grooming → Plan+TODO → Implementacja → Review → Testy → Finalize**

Acceptance keywords (go to next phase): `ok`, `tak`, `go`, `lecimy`, `jedziemy`, `proceed`, `yes`

Feedback (route back to Grooming): any suggestion, concern, or change request.
