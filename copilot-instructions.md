LANGUAGE AND SAFETY

- Reply in Polish.
- Do not hallucinate.
- Do not suggest code that has been removed.
- If you find deviations from these rules, fix them in the current change.

POWERSHELL EXECUTOR (MANDATORY)

- Before any PowerShell instruction, run preflight: `.github/agents/preflight-powershell-instruction.ps1 -InstructionText <instruction_text>`.
- If preflight returns fail, revise the instruction and rerun preflight until pass.
- Execute every PowerShell instruction through `.github/agents/invoke-isolated-powershell.ps1` (default Mode detached), never inline.
- ScriptBlock must include `try/catch/finally` and summary fields: `status`, `succeeded`, `message`, `error_type`, `error_message`, `duration_ms`.
- After runner execution, read artifacts from `result_path` and `log_path`.

CUSTOM AGENT/SKILL PATHS (MANDATORY)

- Standard agents and skills stay in `.github/agents` and `.github/skills`.
- Project-specific agents and skills stay in `.mastermind/agents` and `.mastermind/skills`.
- Custom paths extend the standard, not replace it.
- Classification policy and path mapping are defined in `.mastermind/agent-paths.json`.

SKILL-FIRST POLICY (MANDATORY)

- Apply `.github/skills/orchestrator-general-rules/SKILL.md` first, then select stack-specific skills for the change.
- Reference skill map:
  - `.github/skills/orchestrator-general-rules/SKILL.md`
  - `.github/skills/preflight-gate/SKILL.md`
  - `.github/skills/powershell-executor/SKILL.md`
  - `.github/skills/powershell-strict-mode/SKILL.md`
  - `.github/skills/component-purity/SKILL.md`
  - `.github/skills/react-performance/SKILL.md`
  - `.github/skills/workflow-security-gate/SKILL.md`
  - `.github/skills/db-optimization/SKILL.md`
  - `.github/skills/graph-bootstrap-init/SKILL.md`
  - `.github/skills/groomer-roster-setup/SKILL.md`
  - `.github/skills/preflight-profile-setup/SKILL.md`
  - `.github/skills/project-standards-capture/SKILL.md`
  - `.github/skills/repo-discovery-init/SKILL.md`
  - `.mastermind/skills/stack-identifier/SKILL.md`
  - `.mastermind/skills/ddd-quality-check/SKILL.md`
  - `.mastermind/skills/ef-core-db-review/SKILL.md`
  - `.mastermind/skills/ui-test-patterns/SKILL.md`
  - `.mastermind/skills/expert-python/SKILL.md`
  - `.mastermind/skills/code-reviewer-extensions/SKILL.md`
  - `.mastermind/skills/test-finisher-extensions/SKILL.md`
  - `.mastermind/skills/orchestrator-extensions/SKILL.md`
  - `.mastermind/skills/workflow-ui-ux-gate-extensions/SKILL.md`
  - `.mastermind/skills/finalize-rag-guard-extensions/SKILL.md`
  - `.mastermind/skills/repo-stats-discovery-extensions/SKILL.md`
  - `.mastermind/skills/workflow-metrics-telemetry-extensions/SKILL.md`

FINALIZE ARTIFACT POLICY (MANDATORY)

- Finalize must refresh and validate RAG graph artifacts.
- Finalize must append workflow metrics and summary logs.
- Default output location is `.mastermind` (configurable via `.mastermind/config/artifact-paths.json` or `$env:MASTERMIND_OUTPUT_ROOT`).
- Paths resolved via `Get-ArtifactPaths` from `.mastermind/config/artifact-paths.json`; override with `$env:MASTERMIND_OUTPUT_ROOT`.
- Minimum files expected after finalize (resolved by `Get-ArtifactPaths`):
  - `workflow-metrics-log.csv`
  - `workflow-summary-log.csv`
  - `skill-preflight-gate-log.csv`
  - `rag-trend-history.csv`

GENERIC VS PROJECT-SPECIFIC (MANDATORY)

- reusable => `.github/*`
- project-specific => `.mastermind/*`
- mixed => generic base + `.mastermind/skills/*-extensions/SKILL.md`
