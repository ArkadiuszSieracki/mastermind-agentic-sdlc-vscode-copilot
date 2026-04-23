# rag-repeatable-ops

## Goal

Stabilize RAG operations in a repeatable cycle: same input, same steps, predictable output. Limit ad-hoc scanning and accidental out-of-scope changes.

## When to use

- When refreshing domain knowledge or RAG graph.
- When improving retrieval quality (domain noise, duplicates, coverage gaps).
- When selective refresh is needed without full rebuild.
- When workflow was unstable and requires deterministic process.

## Standard process

1. Define operation scope: domains, sources, expected artifacts, and quality criteria.
2. Run query only on defined scope; collect baseline numbers (nodes, edges, coverage).
3. Build change plan: deduplication, normalization, missing links, priorities.
4. Run build in deterministic mode (fixed parameters, no random scanning).
5. Validate output with quality and domain-integrity metrics.
6. If validation fails, fix only the indicated area and repeat from step 4.
7. Finalize: save metrics, decisions, and artifacts; mark scope as closed.

## Reference commands

- query: run query only for defined scope, without wildcard scan.
- build: rebuild only targeted domains with fixed parameter set.
- validate: check domain integrity, duplicates, coverage, and edge consistency.
- finalize: save operation result, metrics, and Definition of Done status.

## Output mode

- By default run query/build/finalize in `OutputMode quiet` so success does not pollute stdout.
- On error first read `.github/agents/diagnostics/*.json`, then retry in `OutputMode diagnostic`.
- When using `EmitJson`, do not mix parseable JSON with extra stdout lines.

### 3-step procedure

1. Run quiet: execute step with `-OutputMode quiet`.
2. Failure check: on error check bundle in `.github/agents/diagnostics/*.json`.
3. Retry diagnostic: repeat only failed step with `-OutputMode diagnostic`.

### Command examples (PowerShell)

```powershell
# Do not run `pwsh ...` directly from VS Code terminal profile; use runner or fallback executable resolution.
# Runner-first pattern (Mode detached): run target command inside ScriptBlockText.
# query: default quiet
$instructionText = @'
try {
    .github/agents/query-rag-graph.ps1 -ProjectRoot . -OutputMode quiet
    [PSCustomObject]@{ status='pass'; succeeded=$true; message='Execution succeeded.'; error_type=''; error_message=''; duration_ms=0 } | ConvertTo-Json -Compress | Write-Output
}
catch {
    [PSCustomObject]@{ status='fail'; succeeded=$false; message='Execution failed.'; error_type=$_.Exception.GetType().FullName; error_message=$_.Exception.Message; duration_ms=0 } | ConvertTo-Json -Compress | Write-Output
}
finally {}
'@
.github/agents/invoke-isolated-powershell.ps1 -Mode detached -ScriptBlockText $instructionText -TimeoutSec 120 -EmitJson

# query: retry only after failure
$instructionText = @'
try {
    .github/agents/query-rag-graph.ps1 -ProjectRoot . -OutputMode diagnostic
    [PSCustomObject]@{ status='pass'; succeeded=$true; message='Execution succeeded.'; error_type=''; error_message=''; duration_ms=0 } | ConvertTo-Json -Compress | Write-Output
}
catch {
    [PSCustomObject]@{ status='fail'; succeeded=$false; message='Execution failed.'; error_type=$_.Exception.GetType().FullName; error_message=$_.Exception.Message; duration_ms=0 } | ConvertTo-Json -Compress | Write-Output
}
finally {}
'@
.github/agents/invoke-isolated-powershell.ps1 -Mode detached -ScriptBlockText $instructionText -TimeoutSec 120 -EmitJson

# For build/finalize use the same pattern, replacing only the target command inside ScriptBlockText.
```

## Safety and quality rules

- Fail-fast on missing input, inconsistent scope, or exceeded quality thresholds.
- No out-of-scope changes; every operation must have explicit target.
- No ad-hoc full-scan unless required by task criteria.
- Every step must be reproducible by an engineer without extra context.
- Save metrics and decisions immediately after validation.

## Definition of Done

- Scope was executed without full random repo scan.
- Quality and integrity validation passed at defined thresholds.
- Changes are deterministic and reproducible (same process, same output).
- Output and metrics were saved, and operation status was closed.
