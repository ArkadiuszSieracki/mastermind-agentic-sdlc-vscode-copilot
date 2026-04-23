Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'RAG workflow refresh metrics scripts' {
    BeforeAll {
        $logMetricsScriptPath = 'c:\Repos\MartousHome\.github\agents\log-workflow-metrics.ps1'
        $buildScriptPath = 'c:\Repos\MartousHome\.github\agents\build-rag-graph.ps1'
        . (Join-Path $PSScriptRoot 'helpers/rag-workflow-refresh-test-support.ps1')
        $artifactPathsSource = 'c:\Repos\MartousHome\.mastermind\config\artifact-paths.json'
    }

    BeforeEach {
        $configDir = Join-Path $TestDrive '.mastermind\config'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        Copy-Item -Path $artifactPathsSource -Destination (Join-Path $configDir 'artifact-paths.json') -Force
    }

    It 'log-workflow-metrics refreshes rag after writing logs' {
        Push-Location $TestDrive
        try {
            New-RagRefreshMocks -IterationFolder 'it-001' -BuildChangedCount 2

            & $logMetricsScriptPath -IterationId 'it-001' -Date '2026-04-10' -Domain 'wizard' -LogPath '.mastermind/workflow-metrics-log.csv' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -QueryTelemetryPath '.mastermind/query-telemetry.csv' -UserDocumentationScriptPath '.\generate-workflow-user-docs.ps1' -UserDocumentationOutputDir 'docs' -WikiExportScriptPath '.\export-workflow-docs.ps1' -WikiExportOutputDir 'docs/wiki-pack' -RagBuildScriptPath '.\build-rag-graph.ps1' -RagOutputDir '.mastermind' -ValidateRagAfterRefresh:$false -EnforceRagWorkflowPhaseCoverage:$false -EnforceRagKnowledgeCoverage:$false -RunSkillPreflightGate:$false | Out-Null

            (Test-Path '.\rag-refresh.marker') | Should -Be $true
            (Test-Path '.\rag-refresh.changedpaths') | Should -Be $true
            (Test-Path '.\.mastermind\workflow-metrics-log.csv') | Should -Be $true
            (Test-Path '.\.mastermind\workflow-summary-log.csv') | Should -Be $true
            (Test-Path '.\docs\pl\wizard\it-001\README.md') | Should -Be $true
            (Test-Path '.\docs\pl\wizard\it-001\user-guide.md') | Should -Be $true
            (Test-Path '.\docs\pl\wizard\it-001\use-cases.md') | Should -Be $true
            (Test-Path '.\docs\pl\wizard\it-001\operations.md') | Should -Be $true
            (Test-Path '.\docs\pl\wizard\it-001\workflow-phases.md') | Should -Be $true
            (Test-Path '.\docs\en\wizard\it-001\README.md') | Should -Be $true
            (Test-Path '.\docs\en\wizard\it-001\user-guide.md') | Should -Be $true
            (Test-Path '.\docs\en\wizard\it-001\use-cases.md') | Should -Be $true
            (Test-Path '.\docs\en\wizard\it-001\operations.md') | Should -Be $true
            (Test-Path '.\docs\en\wizard\it-001\workflow-phases.md') | Should -Be $true
            (Test-Path '.\docs\wiki-pack\01-home.md') | Should -Be $true
            (Test-Path '.\docs\wiki-pack\CONFLUENCE_IMPORT.md') | Should -Be $true
            $changedPaths = Get-Content '.\rag-refresh.changedpaths' -Raw
            $changedPaths | Should -Match '\.mastermind/workflow-metrics-log\.csv'
            $changedPaths | Should -Match '\.mastermind/workflow-summary-log\.csv'
        }
        finally {
            Pop-Location
        }
    }

    It 'log-workflow-metrics invokes skill preflight gate and writes gate log' {
        Push-Location $TestDrive
        try {
            New-RagRefreshMocks -IterationFolder 'it-gate' -BuildChangedCount 2
            Set-Content -Path '.\evaluate-skill-preflight-gate.ps1' -Value @(
                'param([string]$IterationId,[string]$Date,[string]$Domain,[string]$MainFrictionDriver,[string]$NextImprovement,[int]$ReworkLoops,[int]$FailedValidations,[int]$BlockedTasks,[int]$SkillsRejectedTotal,[int]$PreflightChecksPassed,[int]$PreflightChecksTotal,[string]$SummaryLogPath,[string]$LogPath,[string[]]$TouchedPaths=@(),[string]$SkillsUsageMap=''NA'',[switch]$EmitJson)'
                'New-Item -ItemType Directory -Path (Split-Path -Parent $LogPath) -Force | Out-Null'
                'Set-Content -Path ''.\skill-preflight-gate.marker'' -Value ($IterationId + ''|'' + $Domain)'
                'Set-Content -Path $LogPath -Value @(''date,iteration_id,domain,gate_status,next_action,confidence'',''2026-04-10,it-gate,wizard,warn,create-both,high'')'
                'if ($EmitJson) {'
                '  [PSCustomObject]@{ gate_status = ''warn''; next_action = ''create-both''; confidence = ''high'' } | ConvertTo-Json -Depth 4'
                '}'
            )

            & $logMetricsScriptPath -IterationId 'it-gate' -Date '2026-04-10' -Domain 'wizard' -MainFrictionDriver 'pester_cli_flags' -NextImprovement 'add_guard' -LogPath '.mastermind/workflow-metrics-log.csv' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -QueryTelemetryPath '.mastermind/query-telemetry.csv' -UserDocumentationScriptPath '.\generate-workflow-user-docs.ps1' -UserDocumentationOutputDir 'docs' -WikiExportScriptPath '.\export-workflow-docs.ps1' -WikiExportOutputDir 'docs/wiki-pack' -RagBuildScriptPath '.\build-rag-graph.ps1' -RagOutputDir '.mastermind' -ValidateRagAfterRefresh:$false -EnforceRagWorkflowPhaseCoverage:$false -EnforceRagKnowledgeCoverage:$false -RunSkillPreflightGate:$true -SkillPreflightGateScriptPath '.\evaluate-skill-preflight-gate.ps1' -SkillPreflightGateLogPath '.mastermind/skill-preflight-gate-log.csv' | Out-Null

            (Test-Path '.\skill-preflight-gate.marker') | Should -Be $true
            (Test-Path '.\.mastermind\skill-preflight-gate-log.csv') | Should -Be $true
            (Get-Content '.\skill-preflight-gate.marker' -Raw) | Should -Match 'it-gate\|wizard'
        }
        finally {
            Pop-Location
        }
    }

    It 'log-workflow-metrics throws when skill gate returns no JSON output' {
        Push-Location $TestDrive
        try {
            New-RagRefreshMocks -IterationFolder 'it-gate-no-json' -BuildChangedCount 2
            Set-Content -Path '.\evaluate-skill-preflight-gate.ps1' -Value @(
                'param([string]$IterationId,[string]$Date,[string]$Domain,[string]$MainFrictionDriver,[string]$NextImprovement,[int]$ReworkLoops,[int]$FailedValidations,[int]$BlockedTasks,[int]$SkillsRejectedTotal,[int]$PreflightChecksPassed,[int]$PreflightChecksTotal,[string]$SummaryLogPath,[string]$LogPath,[string[]]$TouchedPaths=@(),[string]$SkillsUsageMap=''NA'',[switch]$EmitJson)'
                'New-Item -ItemType Directory -Path (Split-Path -Parent $LogPath) -Force | Out-Null'
                'Set-Content -Path $LogPath -Value @(''date,iteration_id,domain,gate_status,next_action,confidence'',''2026-04-10,it-gate-no-json,wizard,warn,create-both,high'')'
            )

            { & $logMetricsScriptPath -IterationId 'it-gate-no-json' -Date '2026-04-10' -Domain 'wizard' -LogPath '.mastermind/workflow-metrics-log.csv' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -QueryTelemetryPath '.mastermind/query-telemetry.csv' -UserDocumentationScriptPath '.\generate-workflow-user-docs.ps1' -UserDocumentationOutputDir 'docs' -WikiExportScriptPath '.\export-workflow-docs.ps1' -WikiExportOutputDir 'docs/wiki-pack' -RagBuildScriptPath '.\build-rag-graph.ps1' -RagOutputDir '.mastermind' -ValidateRagAfterRefresh:$false -EnforceRagWorkflowPhaseCoverage:$false -EnforceRagKnowledgeCoverage:$false -RunSkillPreflightGate:$true -SkillPreflightGateScriptPath '.\evaluate-skill-preflight-gate.ps1' -SkillPreflightGateLogPath '.mastermind/skill-preflight-gate-log.csv' | Out-Null } | Should -Throw
        }
        finally {
            Pop-Location
        }
    }

    It 'log-workflow-metrics throws when skill gate returns invalid JSON output' {
        Push-Location $TestDrive
        try {
            New-RagRefreshMocks -IterationFolder 'it-gate-invalid-json' -BuildChangedCount 2
            Set-Content -Path '.\evaluate-skill-preflight-gate.ps1' -Value @(
                'param([string]$IterationId,[string]$Date,[string]$Domain,[string]$MainFrictionDriver,[string]$NextImprovement,[int]$ReworkLoops,[int]$FailedValidations,[int]$BlockedTasks,[int]$SkillsRejectedTotal,[int]$PreflightChecksPassed,[int]$PreflightChecksTotal,[string]$SummaryLogPath,[string]$LogPath,[string[]]$TouchedPaths=@(),[string]$SkillsUsageMap=''NA'',[switch]$EmitJson)'
                'New-Item -ItemType Directory -Path (Split-Path -Parent $LogPath) -Force | Out-Null'
                'Set-Content -Path $LogPath -Value @(''date,iteration_id,domain,gate_status,next_action,confidence'',''2026-04-10,it-gate-invalid-json,wizard,warn,create-both,high'')'
                'if ($EmitJson) {'
                "  '{ gate_status: warn }'"
                '}'
            )

            { & $logMetricsScriptPath -IterationId 'it-gate-invalid-json' -Date '2026-04-10' -Domain 'wizard' -LogPath '.mastermind/workflow-metrics-log.csv' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -QueryTelemetryPath '.mastermind/query-telemetry.csv' -UserDocumentationScriptPath '.\generate-workflow-user-docs.ps1' -UserDocumentationOutputDir 'docs' -WikiExportScriptPath '.\export-workflow-docs.ps1' -WikiExportOutputDir 'docs/wiki-pack' -RagBuildScriptPath '.\build-rag-graph.ps1' -RagOutputDir '.mastermind' -ValidateRagAfterRefresh:$false -EnforceRagWorkflowPhaseCoverage:$false -EnforceRagKnowledgeCoverage:$false -RunSkillPreflightGate:$true -SkillPreflightGateScriptPath '.\evaluate-skill-preflight-gate.ps1' -SkillPreflightGateLogPath '.mastermind/skill-preflight-gate-log.csv' | Out-Null } | Should -Throw
        }
        finally {
            Pop-Location
        }
    }

    It 'log-workflow-metrics normalizes unsafe iteration id before CSV write' {
        Push-Location $TestDrive
        try {
            New-RagRefreshMocks -IterationFolder 'it-iteration-normalized' -BuildChangedCount 2
            Set-Content -Path '.\evaluate-skill-preflight-gate.ps1' -Value @(
                'param([string]$IterationId,[string]$Date,[string]$Domain,[string]$MainFrictionDriver,[string]$NextImprovement,[int]$ReworkLoops,[int]$FailedValidations,[int]$BlockedTasks,[int]$SkillsRejectedTotal,[int]$PreflightChecksPassed,[int]$PreflightChecksTotal,[string]$SummaryLogPath,[string]$LogPath,[string[]]$TouchedPaths=@(),[string]$SkillsUsageMap=''NA'',[switch]$EmitJson)'
                'New-Item -ItemType Directory -Path (Split-Path -Parent $LogPath) -Force | Out-Null'
                'Set-Content -Path $LogPath -Value @(''date,iteration_id,domain,gate_status,next_action,confidence'',''2026-04-10,it-iteration-normalized,wizard,ok,none,high'')'
                'if ($EmitJson) {'
                '  [PSCustomObject]@{ gate_status = ''ok''; next_action = ''none''; confidence = ''high'' } | ConvertTo-Json -Depth 4'
                '}'
            )

            & $logMetricsScriptPath -IterationId '\\' -Date '2026-04-10' -Domain 'wizard' -LogPath '.mastermind/workflow-metrics-log.csv' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -QueryTelemetryPath '.mastermind/query-telemetry.csv' -UserDocumentationScriptPath '.\generate-workflow-user-docs.ps1' -UserDocumentationOutputDir 'docs' -WikiExportScriptPath '.\export-workflow-docs.ps1' -WikiExportOutputDir 'docs/wiki-pack' -RagBuildScriptPath '.\build-rag-graph.ps1' -RagOutputDir '.mastermind' -ValidateRagAfterRefresh:$false -EnforceRagWorkflowPhaseCoverage:$false -EnforceRagKnowledgeCoverage:$false -RunSkillPreflightGate:$true -SkillPreflightGateScriptPath '.\evaluate-skill-preflight-gate.ps1' -SkillPreflightGateLogPath '.mastermind/skill-preflight-gate-log.csv' | Out-Null

            $rows = @(Import-Csv '.\.mastermind\workflow-metrics-log.csv')
            $rows.Count | Should -BeGreaterThan 0
            $last = $rows[$rows.Count - 1]
            ([string]$last.iteration_id) | Should -Not -Be '\\'
            ([string]$last.iteration_id) | Should -Match '^auto-\d{8}-\d{6}$'
        }
        finally {
            Pop-Location
        }
    }

    It 'log-workflow-metrics stays quiet by default on success' {
        Push-Location $TestDrive
        try {
            New-RagRefreshMocks -IterationFolder 'it-quiet' -BuildChangedCount 2

            $stdout = @(& $logMetricsScriptPath -IterationId 'it-quiet' -Date '2026-04-10' -Domain 'wizard' -LogPath '.mastermind/workflow-metrics-log.csv' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -QueryTelemetryPath '.mastermind/query-telemetry.csv' -UserDocumentationScriptPath '.\generate-workflow-user-docs.ps1' -UserDocumentationOutputDir 'docs' -WikiExportScriptPath '.\export-workflow-docs.ps1' -WikiExportOutputDir 'docs/wiki-pack' -RagBuildScriptPath '.\build-rag-graph.ps1' -RagOutputDir '.mastermind' -ValidateRagAfterRefresh:$false -EnforceRagWorkflowPhaseCoverage:$false -EnforceRagKnowledgeCoverage:$false -RunSkillPreflightGate:$false)

            $stdout.Count | Should -Be 0
        }
        finally {
            Pop-Location
        }
    }

    It 'writes rag-refresh diagnostic bundle on refresh failure' {
        Push-Location $TestDrive
        try {
            New-RagRefreshMocks -IterationFolder 'it-rag-fail' -BuildChangedCount 2
            Set-Content -Path '.\build-rag-graph.ps1' -Value @(
                'param([string]$ProjectRoot, [string]$OutputDir, [switch]$Incremental, [string[]]$ChangedPaths, [switch]$EmitJson, [switch]$AllowAutomaticFullRebuild, [ValidateSet(''quiet'', ''normal'', ''diagnostic'')][string]$OutputMode = ''quiet'')'
                'throw ''Mock rag refresh failure'''
            )

            { & $logMetricsScriptPath -IterationId 'it-rag-fail' -Date '2026-04-10' -Domain 'wizard' -LogPath '.mastermind/workflow-metrics-log.csv' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -QueryTelemetryPath '.mastermind/query-telemetry.csv' -UserDocumentationScriptPath '.\generate-workflow-user-docs.ps1' -UserDocumentationOutputDir 'docs' -WikiExportScriptPath '.\export-workflow-docs.ps1' -WikiExportOutputDir 'docs/wiki-pack' -RagBuildScriptPath '.\build-rag-graph.ps1' -RagOutputDir '.mastermind' -ValidateRagAfterRefresh:$false -EnforceRagWorkflowPhaseCoverage:$false -EnforceRagKnowledgeCoverage:$false -RunSkillPreflightGate:$false | Out-Null } | Should -Throw

            $bundle = Get-ChildItem '.\.github\agents\diagnostics\*.json' | Select-Object -First 1
            $bundle | Should -Not -BeNullOrEmpty
            $payload = Get-Content $bundle.FullName -Raw | ConvertFrom-Json
            $payload.operation | Should -Be 'rag-refresh'
            $payload.exception_message | Should -Be 'Mock rag refresh failure'
        }
        finally {
            Pop-Location
        }
    }

    It 'writes workflow-finalize diagnostic bundle on finalize failure before rag refresh' {
        Push-Location $TestDrive
        try {
            New-RagRefreshMocks -IterationFolder 'it-finalize-fail' -BuildChangedCount 2
            Set-Content -Path '.\generate-workflow-user-docs.ps1' -Value @(
                'param([string]$IterationId,[string]$Date,[string]$Domain,[string]$SummaryLogPath,[string]$MetricsLogPath,[string]$OutputDir,[switch]$EmitJson)'
                'throw ''Mock docs failure'''
            )

            { & $logMetricsScriptPath -IterationId 'it-finalize-fail' -Date '2026-04-10' -Domain 'wizard' -LogPath '.mastermind/workflow-metrics-log.csv' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -QueryTelemetryPath '.mastermind/query-telemetry.csv' -UserDocumentationScriptPath '.\generate-workflow-user-docs.ps1' -UserDocumentationOutputDir 'docs' -WikiExportScriptPath '.\export-workflow-docs.ps1' -WikiExportOutputDir 'docs/wiki-pack' -RagBuildScriptPath '.\build-rag-graph.ps1' -RagOutputDir '.mastermind' -ValidateRagAfterRefresh:$false -EnforceRagWorkflowPhaseCoverage:$false -EnforceRagKnowledgeCoverage:$false -RunSkillPreflightGate:$false | Out-Null } | Should -Throw

            $bundle = Get-ChildItem '.\.github\agents\diagnostics\*.json' | Select-Object -First 1
            $bundle | Should -Not -BeNullOrEmpty
            $payload = Get-Content $bundle.FullName -Raw | ConvertFrom-Json
            $payload.operation | Should -Be 'workflow-finalize'
            $payload.exception_message | Should -Be 'Mock docs failure'
        }
        finally {
            Pop-Location
        }
    }

    It 'log-workflow-metrics emits summary output in normal mode' {
        Push-Location $TestDrive
        try {
            New-RagRefreshMocks -IterationFolder 'it-normal' -BuildChangedCount 2

            $stdout = @(& $logMetricsScriptPath -IterationId 'it-normal' -Date '2026-04-10' -Domain 'wizard' -LogPath '.mastermind/workflow-metrics-log.csv' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -QueryTelemetryPath '.mastermind/query-telemetry.csv' -UserDocumentationScriptPath '.\generate-workflow-user-docs.ps1' -UserDocumentationOutputDir 'docs' -WikiExportScriptPath '.\export-workflow-docs.ps1' -WikiExportOutputDir 'docs/wiki-pack' -RagBuildScriptPath '.\build-rag-graph.ps1' -RagOutputDir '.mastermind' -ValidateRagAfterRefresh:$false -EnforceRagWorkflowPhaseCoverage:$false -EnforceRagKnowledgeCoverage:$false -RunSkillPreflightGate:$false -OutputMode normal)

            $stdout.Count | Should -BeGreaterThan 0
            ($stdout -join "`n") | Should -Match 'Appended metrics row to'
            ($stdout -join "`n") | Should -Match 'RAG refresh: PASS'
        }
        finally {
            Pop-Location
        }
    }

    It 'log-workflow-metrics auto-ingests repeated friction decision and includes it in refresh changed paths' {
        Push-Location $TestDrive
        try {
            New-RagRefreshMocks -IterationFolder 'friction-it' -BuildChangedCount 3
            Set-WorkflowSummaryRows -Rows @(
                 '2026-04-08,it-old-1,wizard,"x",0.00%,100.00%,100.00%,100.00%,0.00%,NA,pester_cli_flags,add_guard',
                 '2026-04-09,it-old,wizard,"x",0.00%,100.00%,100.00%,100.00%,0.00%,NA,pester_cli_flags,add_guard'
            )
            Set-MockDecisionIngestScript -IncludeSummary:$false -IncludeFullDecisionShape:$true

            & $logMetricsScriptPath -IterationId 'it-new' -Date '2026-04-10' -Domain 'wizard' -MainFrictionDriver 'pester_cli_flags' -NextImprovement 'add_guard' -LogPath '.mastermind/workflow-metrics-log.csv' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -QueryTelemetryPath '.mastermind/query-telemetry.csv' -UserDocumentationScriptPath '.\generate-workflow-user-docs.ps1' -UserDocumentationOutputDir 'docs' -WikiExportScriptPath '.\export-workflow-docs.ps1' -WikiExportOutputDir 'docs/wiki-pack' -RagDecisionIngestScriptPath '.\rag-ingest-decision.ps1' -RagBuildScriptPath '.\build-rag-graph.ps1' -RagOutputDir '.mastermind' -ValidateRagAfterRefresh:$false -EnforceRagWorkflowPhaseCoverage:$false -EnforceRagKnowledgeCoverage:$false -RunSkillPreflightGate:$false -FrictionLookbackIterations 6 -FrictionMinOccurrences 2 | Out-Null

            (Test-Path '.\.mastermind\decisions\friction-wizard-pester_cli_flags.json') | Should -Be $true
            $changedPaths = (Get-Content '.\rag-refresh.changedpaths' -Raw).Trim()
            $changedPaths | Should -Match 'friction-wizard-pester_cli_flags\.json'
        }
        finally {
            Pop-Location
        }
    }

    It 'log-workflow-metrics does not auto-ingest repeated friction when next improvement is unresolved' {
        Push-Location $TestDrive
        try {
            New-RagRefreshMocks -IterationFolder 'unresolved-it' -BuildChangedCount 2
            Set-WorkflowSummaryRows -Rows @(
                '2026-04-09,it-old,wizard,"x",0.00%,100.00%,100.00%,100.00%,0.00%,NA,unresolved_cli_flags,tbd'
            )
            Set-MockDecisionIngestScript -IncludeSummary:$false -IncludeFullDecisionShape:$false

            & $logMetricsScriptPath -IterationId 'it-new' -Date '2026-04-10' -Domain 'wizard' -MainFrictionDriver 'unresolved_cli_flags' -NextImprovement 'tbd' -LogPath '.mastermind/workflow-metrics-log.csv' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -QueryTelemetryPath '.mastermind/query-telemetry.csv' -UserDocumentationScriptPath '.\generate-workflow-user-docs.ps1' -UserDocumentationOutputDir 'docs' -WikiExportScriptPath '.\export-workflow-docs.ps1' -WikiExportOutputDir 'docs/wiki-pack' -RagDecisionIngestScriptPath '.\rag-ingest-decision.ps1' -RagBuildScriptPath '.\build-rag-graph.ps1' -RagOutputDir '.mastermind' -ValidateRagAfterRefresh:$false -EnforceRagWorkflowPhaseCoverage:$false -EnforceRagKnowledgeCoverage:$false -RunSkillPreflightGate:$false -FrictionLookbackIterations 6 -FrictionMinOccurrences 2 -RequireKnownSolutionForAutoIngest:$true | Out-Null

            (Test-Path '.\.mastermind\decisions\friction-wizard-unresolved_cli_flags.json') | Should -Be $false
            $changedPaths = (Get-Content '.\rag-refresh.changedpaths' -Raw).Trim()
            $changedPaths | Should -Not -Match 'friction-wizard-unresolved_cli_flags\.json'
        }
        finally {
            Pop-Location
        }
    }

    It 'log-workflow-metrics adds extended analysis to auto-ingested decision when issue spans many iterations' {
        Push-Location $TestDrive
        try {
            New-RagRefreshMocks -IterationFolder 'analysis-it' -BuildChangedCount 3
            Set-WorkflowSummaryRows -Rows @(
                 '2026-04-07,it-0,wizard,"x",50.00%,75.00%,88.00%,55.00%,15.00%,NA,pester_cli_flags,add_guard',
                 '2026-04-08,it-1,wizard,"x",40.00%,80.00%,90.00%,60.00%,10.00%,NA,pester_cli_flags,add_guard',
                 '2026-04-09,it-2,wizard,"x",30.00%,85.00%,92.00%,70.00%,5.00%,NA,pester_cli_flags,add_guard'
            )
            Set-MockDecisionIngestScript -IncludeSummary:$true

            & $logMetricsScriptPath -IterationId 'it-3' -Date '2026-04-10' -Domain 'wizard' -MainFrictionDriver 'pester_cli_flags' -NextImprovement 'add_guard' -LogPath '.mastermind/workflow-metrics-log.csv' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -QueryTelemetryPath '.mastermind/query-telemetry.csv' -UserDocumentationScriptPath '.\generate-workflow-user-docs.ps1' -UserDocumentationOutputDir 'docs' -WikiExportScriptPath '.\export-workflow-docs.ps1' -WikiExportOutputDir 'docs/wiki-pack' -RagDecisionIngestScriptPath '.\rag-ingest-decision.ps1' -RagBuildScriptPath '.\build-rag-graph.ps1' -RagOutputDir '.mastermind' -ValidateRagAfterRefresh:$false -EnforceRagWorkflowPhaseCoverage:$false -EnforceRagKnowledgeCoverage:$false -RunSkillPreflightGate:$false -FrictionLookbackIterations 6 -FrictionMinOccurrences 2 -FrictionExtendedAnalysisMinOccurrences 3 | Out-Null

            $decisionPath = '.\.mastermind\decisions\friction-wizard-pester_cli_flags.json'
            (Test-Path $decisionPath) | Should -Be $true
            $decision = Get-Content $decisionPath -Raw | ConvertFrom-Json
            ([string]$decision.summary) | Should -Match 'Analysis:'
            ([string]$decision.summary) | Should -Match 'Avg metrics:'
        }
        finally {
            Pop-Location
        }
    }

    It 'incremental rebuild updates workflow nodes for changed metrics logs' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.mastermind' -Force | Out-Null
            Set-Content -Path '.\.mastermind\workflow-metrics-log.csv' -Value @(
                'date,iteration_id,domain,completed_tasks,rework_loops,failed_validations,blocked_tasks,user_clarification_turns,behavior_correction_events,all_user_turns_in_iteration,wfi,uca,tasks_completed_without_reopen,fpy,passed_validation_runs,all_validation_runs,vpr,premium_tokens_total,premium_tokens_month_to_date,monthly_premium_token_budget,avg_premium_tokens_per_iteration,pti,ptb,premium_requests_used,monthly_premium_requests_budget,prb,preflight_checks_passed,preflight_checks_total,pfr,skills_used_total,skills_rejected_total,srr,skills_usage_map,skills_rejected_map,skill_rejection_notes,mtcr,main_friction_driver,next_improvement',
                '2026-04-10,it-inc,wizard,1,0,0,0,0,0,1,0.00%,0.00%,1,100.00%,1,1,100.00%,0,0,NA,NA,0.00,NA,0,NA,NA,1,1,100.00%,0,0,0.00%,NA,NA,NA,NA,none,keep incremental'
            )
            Set-Content -Path '.\.mastermind\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-10,it-inc,wizard,"WFI 0.00% | VPR 100.00%",0.00%,100.00%,100.00%,100.00%,0.00%,NA,none,keep incremental'
            )

            & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' -AllowAutomaticFullRebuild | Out-Null
            & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' -Incremental -ChangedPaths '.mastermind/workflow-metrics-log.csv' | Out-Null

            $graph = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json
            @($graph.nodes | Where-Object { $_.type -eq 'workflow_stats' }).Count | Should -BeGreaterThan 0
            @($graph.nodes | Where-Object { $_.type -eq 'test_signal' }).Count | Should -BeGreaterThan 0
        }
        finally {
            Pop-Location
        }
    }
}
