Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Set-WorkflowFinalizeCommonMocks {
    param(
        [Parameter(Mandatory = $true)]
        [string]$IterationId,
        [bool]$QualityPassed = $true,
        [string]$QualityStatus = 'pass',
        [string]$QualityMessage = 'ok',
        [string]$QualityRecommendation = ''
    )

    $script:WorkflowFinalizeTestIterationId = $IterationId
    $script:WorkflowFinalizeQualityPassed = $QualityPassed
    $script:WorkflowFinalizeQualityStatus = $QualityStatus
    $script:WorkflowFinalizeQualityMessage = $QualityMessage
    $script:WorkflowFinalizeQualityRecommendation = $QualityRecommendation

    Mock Resolve-WorkflowOutputMode { 'quiet' }
    Mock New-WorkflowTranscriptWriter { $null }
    Mock Close-WorkflowTranscriptWriter { }
    Mock Write-WorkflowTranscriptLine { }
    Mock Write-WorkflowDiagnostic { }
    Mock Write-WorkflowInfo { }
    Mock New-WorkflowMetricRows {
        @{
            row = [PSCustomObject]@{ date = '2026-04-23'; iteration_id = $script:WorkflowFinalizeTestIterationId; domain = 'wizard' }
            summaryRow = [PSCustomObject]@{ date = '2026-04-23'; iteration_id = $script:WorkflowFinalizeTestIterationId; domain = 'wizard' }
        }
    }
    Mock Get-ArtifactPaths { @{ rag_trend_history = '.mastermind/rag-trend-history.csv' } }
    Mock Test-RagQualityGuard {
        [PSCustomObject]@{
            passed = $script:WorkflowFinalizeQualityPassed
            status = $script:WorkflowFinalizeQualityStatus
            message = $script:WorkflowFinalizeQualityMessage
            recommendation = $script:WorkflowFinalizeQualityRecommendation
        }
    }
}

function New-WorkflowFinalizeTestConfig {
    param(
        [Parameter(Mandatory = $true)]
        [string]$IterationId,
        [Parameter(Mandatory = $true)]
        [string]$RagValidatorScriptPath,
        [Parameter(Mandatory = $true)]
        [string]$RagTrendSnapshotScriptPath,
        [bool]$EnforceRagWorkflowPhaseCoverage = $true,
        [string[]]$RequiredRagWorkflowPhases = @('analysis', 'implementation', 'review')
    )

    return @{
        IterationId = $IterationId
        Date = '2026-04-23'
        Domain = 'wizard'
        MetricData = @{}
        OutputMode = 'quiet'
        EnableTranscript = $false
        DryRun = $false
        RefreshRag = $true
        LogPath = '.mastermind/workflow-metrics-log.csv'
        SummaryLogPath = '.mastermind/workflow-summary-log.csv'
        GenerateUserDocumentation = $false
        GenerateWikiExport = $false
        EnforceRagWorkflowPhaseCoverage = $EnforceRagWorkflowPhaseCoverage
        QueryTelemetryPath = '.mastermind/query-telemetry.csv'
        RequiredRagWorkflowPhases = $RequiredRagWorkflowPhases
        AdditionalRagChangedPaths = @()
        AutoIngestRepeatedFrictionDecision = $false
        RagOutputDir = '.mastermind'
        RagBuildScriptPath = '.github/agents/build-rag-graph.ps1'
        ValidateRagAfterRefresh = $false
        RagValidatorScriptPath = $RagValidatorScriptPath
        IncludeGitChangedPathsInRagRefresh = $false
        EnforceRagKnowledgeCoverage = $false
        RunSkillPreflightGate = $false
        RagTrendSnapshotScriptPath = $RagTrendSnapshotScriptPath
        RagTrendHistoryPath = '.mastermind/rag-trend-history.csv'
        RagTrendSnapshotDays = 7
        SkipRagTrendSnapshot = $false
    }
}
