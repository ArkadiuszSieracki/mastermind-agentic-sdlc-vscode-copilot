Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function New-RagRefreshMocks {
    param(
        [string]$IterationFolder,
        [int]$BuildChangedCount = 2
    )

    New-Item -ItemType Directory -Path '.\.github\agents' -Force | Out-Null
    New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
    New-Item -ItemType Directory -Path '.\.github\agents\rag\decisions' -Force | Out-Null
    New-Item -ItemType Directory -Path '.\.mastermind\diagnostics' -Force | Out-Null
    New-Item -ItemType Directory -Path '.\.mastermind\rag' -Force | Out-Null
    New-Item -ItemType Directory -Path '.\.mastermind' -Force | Out-Null
    New-Item -ItemType Directory -Path '.\.github\agents\diagnostics' -Force | Out-Null
    Get-ChildItem '.\.github\agents\diagnostics\*.json' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    Set-Content -Path '.\.mastermind\rag\graph.json' -Value '{"nodes":[],"edges":[]}'
    Set-Content -Path '.\.github\agents\rag\graph.json' -Value '{"nodes":[],"edges":[]}'
    Set-Content -Path '.\.github\agents\rag\full-build.marker' -Value 'seeded-for-test'

    Set-Content -Path '.\generate-workflow-user-docs.ps1' -Value @(
        'param([string]$IterationId,[string]$Date,[string]$Domain,[string]$SummaryLogPath,[string]$MetricsLogPath,[string]$OutputDir,[switch]$EmitJson)'
        "`$dPl = Join-Path `$OutputDir 'pl/wizard/$IterationFolder'"
        "`$dEn = Join-Path `$OutputDir 'en/wizard/$IterationFolder'"
        'New-Item -ItemType Directory -Path $dPl -Force | Out-Null'
        'New-Item -ItemType Directory -Path $dEn -Force | Out-Null'
        'Set-Content -Path (Join-Path $dPl ''README.md'') -Value ''# Iteration docs PL'''
        'Set-Content -Path (Join-Path $dPl ''user-guide.md'') -Value ''# User docs PL'''
        'Set-Content -Path (Join-Path $dPl ''use-cases.md'') -Value ''# Use cases PL'''
        'Set-Content -Path (Join-Path $dPl ''operations.md'') -Value ''# Ops PL'''
        'Set-Content -Path (Join-Path $dPl ''workflow-phases.md'') -Value ''# Phases PL'''
        'Set-Content -Path (Join-Path $dEn ''README.md'') -Value ''# Iteration docs EN'''
        'Set-Content -Path (Join-Path $dEn ''user-guide.md'') -Value ''# User docs EN'''
        'Set-Content -Path (Join-Path $dEn ''use-cases.md'') -Value ''# Use cases EN'''
        'Set-Content -Path (Join-Path $dEn ''operations.md'') -Value ''# Ops EN'''
        'Set-Content -Path (Join-Path $dEn ''workflow-phases.md'') -Value ''# Phases EN'''
        'if ($EmitJson) {'
        "  [PSCustomObject]@{ docs_root = 'docs'; docs_root_pl = 'docs/pl'; docs_root_en = 'docs/en'; iteration_index = 'docs/pl/wizard/$IterationFolder/README.md'; user_guide = 'docs/pl/wizard/$IterationFolder/user-guide.md'; use_cases = 'docs/pl/wizard/$IterationFolder/use-cases.md'; operations = 'docs/pl/wizard/$IterationFolder/operations.md'; workflow_phases = 'docs/pl/wizard/$IterationFolder/workflow-phases.md'; iteration_index_pl = 'docs/pl/wizard/$IterationFolder/README.md'; user_guide_pl = 'docs/pl/wizard/$IterationFolder/user-guide.md'; use_cases_pl = 'docs/pl/wizard/$IterationFolder/use-cases.md'; operations_pl = 'docs/pl/wizard/$IterationFolder/operations.md'; workflow_phases_pl = 'docs/pl/wizard/$IterationFolder/workflow-phases.md'; iteration_index_en = 'docs/en/wizard/$IterationFolder/README.md'; user_guide_en = 'docs/en/wizard/$IterationFolder/user-guide.md'; use_cases_en = 'docs/en/wizard/$IterationFolder/use-cases.md'; operations_en = 'docs/en/wizard/$IterationFolder/operations.md'; workflow_phases_en = 'docs/en/wizard/$IterationFolder/workflow-phases.md' } | ConvertTo-Json -Depth 4"
        '}'
    )

    Set-Content -Path '.\export-workflow-docs.ps1' -Value @(
        'param([string]$DocsRoot,[string]$OutputDir,[string]$Domain,[string]$IterationId,[switch]$EmitJson)'
        'New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null'
        'Set-Content -Path (Join-Path $OutputDir ''01-home.md'') -Value ''# Home'''
        'Set-Content -Path (Join-Path $OutputDir ''CONFLUENCE_IMPORT.md'') -Value ''# Confluence'''
        'if ($EmitJson) {'
        '  [PSCustomObject]@{ home = ''docs/wiki-pack/01-home.md''; confluence_import = ''docs/wiki-pack/CONFLUENCE_IMPORT.md'' } | ConvertTo-Json -Depth 4'
        '}'
    )

    Set-Content -Path '.\.github\agents\query-telemetry.csv' -Value @(
        'date,query_hash,answer_mode,workflow_phase,query_type,cache_hit,result_count,actionable_hit,freshness_hit_rate,decision_grounding_rate,context_chars,context_lines,output_chars_generated,output_lines_generated,context_waste_ratio,input_tokens_est,output_tokens_est,latency_ms,usefulness_score,top_node_ids',
        '2026-04-10T09:00:00,q1,retrieval,analysis,general,0,1,1,0,0,120,1,40,1,66,30,10,50,70,"a"',
        '2026-04-10T09:10:00,q2,retrieval,implementation,general,0,1,1,0,0,120,1,40,1,66,30,10,55,72,"b"',
        '2026-04-10T09:20:00,q3,retrieval,review,general,0,1,1,0,0,120,1,40,1,66,30,10,60,74,"c"'
    )
    Set-Content -Path '.\.mastermind\query-telemetry.csv' -Value @(
        'date,query_hash,answer_mode,workflow_phase,query_type,cache_hit,result_count,actionable_hit,freshness_hit_rate,decision_grounding_rate,context_chars,context_lines,output_chars_generated,output_lines_generated,context_waste_ratio,input_tokens_est,output_tokens_est,latency_ms,usefulness_score,top_node_ids',
        '2026-04-10T09:00:00,q1,retrieval,analysis,general,0,1,1,0,0,120,1,40,1,66,30,10,50,70,"a"',
        '2026-04-10T09:10:00,q2,retrieval,implementation,general,0,1,1,0,0,120,1,40,1,66,30,10,55,72,"b"',
        '2026-04-10T09:20:00,q3,retrieval,review,general,0,1,1,0,0,120,1,40,1,66,30,10,60,74,"c"'
    )

    Set-Content -Path '.\build-rag-graph.ps1' -Value @(
        'param([string]$ProjectRoot, [string]$OutputDir, [switch]$Incremental, [string[]]$ChangedPaths, [switch]$EmitJson, [switch]$AllowAutomaticFullRebuild, [ValidateSet(''quiet'', ''normal'', ''diagnostic'')][string]$OutputMode = ''quiet'', [switch]$Quiet, [switch]$Diagnostic)'
        'New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null'
        'Set-Content -Path ''.\rag-refresh.marker'' -Value "$ProjectRoot|$OutputDir"'
        'Set-Content -Path ''.\rag-refresh.changedpaths'' -Value ($ChangedPaths -join '';'')'
        'if ($EmitJson) {'
        "  [PSCustomObject]@{ mode = 'incremental'; changed = $BuildChangedCount; node_count = 1; edge_count = 0 } | ConvertTo-Json -Depth 4"
        '}'
    )
}

function Set-WorkflowSummaryRows {
    param([string[]]$Rows)

    Set-Content -Path '.mastermind\workflow-summary-log.csv' -Value @(
        'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement'
    )

    foreach ($line in $Rows) {
        Add-Content -Path '.mastermind\workflow-summary-log.csv' -Value $line
    }
}

function Set-MockDecisionIngestScript {
    param(
        [bool]$IncludeSummary = $false,
        [bool]$IncludeFullDecisionShape = $true
    )

    if ($IncludeSummary) {
        Set-Content -Path '.\rag-ingest-decision.ps1' -Value @(
            'param([string]$ProjectRoot,[string]$DecisionsDir=''.mastermind/decisions'',[string]$Id,[string]$Title,[string]$Summary,[string]$Domain,[string]$Status,[string]$Date,[string[]]$Tags,[string[]]$Files,[bool]$RefreshRag,[string]$RagOutputDir,[switch]$EmitJson)'
            '$targetDir = Join-Path $ProjectRoot $DecisionsDir'
            'New-Item -ItemType Directory -Path $targetDir -Force | Out-Null'
            '$safe = ($Id.ToLowerInvariant() -replace ''[^a-z0-9\-_]+'',''-'').Trim(''-'')'
            '$path = Join-Path $targetDir ($safe + ''.json'')'
            '$payload = ''{"id":"'' + $safe + ''","title":"auto friction","summary":"'' + $Summary.Replace(''"'','''') + ''","domain":"agents","status":"accepted","date":"2026-04-10","tags":[],"files":[],"features":[]}'''
            'Set-Content -Path $path -Value $payload'
            'if ($EmitJson) { [PSCustomObject]@{ decision_id = $safe; file = $path; refresh_rag = ''SKIP'' } | ConvertTo-Json -Depth 4 }'
        )
        return
    }

    if ($IncludeFullDecisionShape) {
        Set-Content -Path '.\rag-ingest-decision.ps1' -Value @(
            'param([string]$ProjectRoot,[string]$DecisionsDir=''.mastermind/decisions'',[string]$Id,[string]$Title,[string]$Summary,[string]$Domain,[string]$Status,[string]$Date,[string[]]$Tags,[string[]]$Files,[bool]$RefreshRag,[string]$RagOutputDir,[switch]$EmitJson)'
            '$targetDir = Join-Path $ProjectRoot $DecisionsDir'
            'New-Item -ItemType Directory -Path $targetDir -Force | Out-Null'
            '$safe = ($Id.ToLowerInvariant() -replace ''[^a-z0-9\-_]+'',''-'').Trim(''-'')'
            '$path = Join-Path $targetDir ($safe + ''.json'')'
            'Set-Content -Path $path -Value (''{"id":"'' + $safe + ''","title":"auto friction","summary":"auto","domain":"agents","status":"accepted","date":"2026-04-10","tags":[],"files":[],"features":[]}'' )'
            'if ($EmitJson) { [PSCustomObject]@{ decision_id = $safe; file = $path; refresh_rag = ''SKIP'' } | ConvertTo-Json -Depth 4 }'
        )
        return
    }

    Set-Content -Path '.\rag-ingest-decision.ps1' -Value @(
        'param([string]$ProjectRoot,[string]$DecisionsDir=''.mastermind/decisions'',[string]$Id,[string]$Title,[string]$Summary,[string]$Domain,[string]$Status,[string]$Date,[string[]]$Tags,[string[]]$Files,[bool]$RefreshRag,[string]$RagOutputDir,[switch]$EmitJson)'
        '$targetDir = Join-Path $ProjectRoot $DecisionsDir'
        'New-Item -ItemType Directory -Path $targetDir -Force | Out-Null'
        '$safe = ($Id.ToLowerInvariant() -replace ''[^a-z0-9\-_]+'',''-'').Trim(''-'')'
        '$path = Join-Path $targetDir ($safe + ''.json'')'
        'Set-Content -Path $path -Value (''{"id":"'' + $safe + ''"}'')'
        'if ($EmitJson) { [PSCustomObject]@{ decision_id = $safe; file = $path; refresh_rag = ''SKIP'' } | ConvertTo-Json -Depth 4 }'
    )
}
