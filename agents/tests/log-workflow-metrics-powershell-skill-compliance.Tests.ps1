Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'log-workflow-metrics PowerShell skill compliance' {
    BeforeAll {
        $logMetricsScriptPath = 'c:\Repos\MartousHome\.github\agents\log-workflow-metrics.ps1'
        . (Join-Path $PSScriptRoot 'helpers/rag-workflow-refresh-test-support.ps1')
        $artifactPathsSource = 'c:\Repos\MartousHome\.mastermind\config\artifact-paths.json'
    }

    BeforeEach {
        $configDir = Join-Path $TestDrive '.mastermind\config'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        Copy-Item -Path $artifactPathsSource -Destination (Join-Path $configDir 'artifact-paths.json') -Force
    }

    It 'auto-adds powershell skills to usage map when ps1 file is touched' {
        Push-Location $TestDrive
        try {
            New-RagRefreshMocks -IterationFolder 'it-ps-compliance' -BuildChangedCount 0
            Set-Content -Path '.\evaluate-skill-preflight-gate.ps1' -Value @(
                'param([string]$IterationId,[string]$Date,[string]$Domain,[string]$MainFrictionDriver,[string]$NextImprovement,[int]$ReworkLoops,[int]$FailedValidations,[int]$BlockedTasks,[int]$SkillsRejectedTotal,[int]$PreflightChecksPassed,[int]$PreflightChecksTotal,[string]$SummaryLogPath,[string]$LogPath,[switch]$EmitJson,[string[]]$TouchedPaths=@(),[string]$SkillsUsageMap=''NA'')'
                'New-Item -ItemType Directory -Path (Split-Path -Parent $LogPath) -Force | Out-Null'
                'Set-Content -Path $LogPath -Value @(''date,iteration_id,domain,gate_status,next_action,confidence'',''2026-04-10,it-ps-compliance,general,pass,none,low'')'
                'if ($EmitJson) {'
                '  [PSCustomObject]@{ gate_status = ''pass''; next_action = ''none''; confidence = ''low''; powershell_guard_passed = $true } | ConvertTo-Json -Depth 4'
                '}'
            )

            & $logMetricsScriptPath -IterationId 'it-ps-compliance' -Date '2026-04-10' -Domain 'general' -LogPath '.mastermind/workflow-metrics-log.csv' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -QueryTelemetryPath '.mastermind/query-telemetry.csv' -UserDocumentationScriptPath '.\generate-workflow-user-docs.ps1' -UserDocumentationOutputDir 'docs' -WikiExportScriptPath '.\export-workflow-docs.ps1' -WikiExportOutputDir 'docs/wiki-pack' -RagBuildScriptPath '.\build-rag-graph.ps1' -RagOutputDir '.mastermind' -ValidateRagAfterRefresh:$false -EnforceRagWorkflowPhaseCoverage:$false -EnforceRagKnowledgeCoverage:$false -RunSkillPreflightGate:$true -SkillPreflightGateScriptPath '.\evaluate-skill-preflight-gate.ps1' -SkillPreflightGateLogPath '.mastermind/skill-preflight-gate-log.csv' -SkillsUsageMap 'NA' -AdditionalRagChangedPaths @('.github/agents/some-script.ps1') | Out-Null

            $rows = @(Import-Csv '.\.mastermind\workflow-metrics-log.csv')
            $rows.Count | Should -BeGreaterThan 0
            $last = $rows[$rows.Count - 1]
            ([string]$last.skills_usage_map) | Should -Match 'powershell-executor'
            ([string]$last.skills_usage_map) | Should -Match 'powershell-strict-mode'
        }
        finally {
            Pop-Location
        }
    }

    It 'leaves usage map unchanged when no ps1 files are touched' {
        Push-Location $TestDrive
        try {
            New-RagRefreshMocks -IterationFolder 'it-no-ps' -BuildChangedCount 0
            Set-Content -Path '.\evaluate-skill-preflight-gate.ps1' -Value @(
                'param([string]$IterationId,[string]$Date,[string]$Domain,[string]$MainFrictionDriver,[string]$NextImprovement,[int]$ReworkLoops,[int]$FailedValidations,[int]$BlockedTasks,[int]$SkillsRejectedTotal,[int]$PreflightChecksPassed,[int]$PreflightChecksTotal,[string]$SummaryLogPath,[string]$LogPath,[switch]$EmitJson,[string[]]$TouchedPaths=@(),[string]$SkillsUsageMap=''NA'')'
                'New-Item -ItemType Directory -Path (Split-Path -Parent $LogPath) -Force | Out-Null'
                'Set-Content -Path $LogPath -Value @(''date,iteration_id,domain,gate_status,next_action,confidence'',''2026-04-10,it-no-ps,general,pass,none,low'')'
                'if ($EmitJson) {'
                '  [PSCustomObject]@{ gate_status = ''pass''; next_action = ''none''; confidence = ''low''; powershell_guard_passed = $true } | ConvertTo-Json -Depth 4'
                '}'
            )

            & $logMetricsScriptPath -IterationId 'it-no-ps' -Date '2026-04-10' -Domain 'general' -LogPath '.mastermind/workflow-metrics-log.csv' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -QueryTelemetryPath '.mastermind/query-telemetry.csv' -UserDocumentationScriptPath '.\generate-workflow-user-docs.ps1' -UserDocumentationOutputDir 'docs' -WikiExportScriptPath '.\export-workflow-docs.ps1' -WikiExportOutputDir 'docs/wiki-pack' -RagBuildScriptPath '.\build-rag-graph.ps1' -RagOutputDir '.mastermind' -ValidateRagAfterRefresh:$false -EnforceRagWorkflowPhaseCoverage:$false -EnforceRagKnowledgeCoverage:$false -RunSkillPreflightGate:$true -SkillPreflightGateScriptPath '.\evaluate-skill-preflight-gate.ps1' -SkillPreflightGateLogPath '.mastermind/skill-preflight-gate-log.csv' -SkillsUsageMap 'custom-skill:2' -AdditionalRagChangedPaths @('.github/agents/something.md') | Out-Null

            $rows = @(Import-Csv '.\.mastermind\workflow-metrics-log.csv')
            $rows.Count | Should -BeGreaterThan 0
            $last = $rows[$rows.Count - 1]
            ([string]$last.skills_usage_map) | Should -Be 'custom-skill:2'
        }
        finally {
            Pop-Location
        }
    }
}
