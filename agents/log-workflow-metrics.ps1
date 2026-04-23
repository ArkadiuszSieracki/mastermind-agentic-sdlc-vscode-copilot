param(
    [string]$IterationId,
    [string]$Date = (Get-Date -Format 'yyyy-MM-dd'),
    [string]$Domain = 'general',
    [int]$CompletedTasks = 0,
    [int]$ReworkLoops = 0,
    [int]$FailedValidations = 0,
    [int]$BlockedTasks = 0,
    [int]$UserClarificationTurns = 0,
    [int]$BehaviorCorrectionEvents = 0,
    [int]$AllUserTurnsInIteration = 0,
    [int]$TasksCompletedWithoutReopen = 0,
    [int]$PassedValidationRuns = 0,
    [int]$AllValidationRuns = 0,
    [long]$PremiumTokensTotal = 0,
    [long]$PremiumTokensMonthToDate = 0,
    [long]$MonthlyPremiumTokenBudget = 0,
    [long]$AvgPremiumTokensPerIteration = 0,
    [double]$PremiumUsagePercent = -1,
    [long]$PremiumRequestsUsed = 0,
    [long]$MonthlyPremiumRequestsBudget = 0,
    [double]$PremiumRequestsUsagePercent = -1,
    [int]$PreflightChecksPassed = 0,
    [int]$PreflightChecksTotal = 0,
    [int]$SkillsUsedTotal = 0,
    [int]$SkillsRejectedTotal = 0,
    [string]$SkillsUsageMap = 'NA',
    [string]$SkillsRejectedMap = 'NA',
    [string]$SkillRejectionNotes = 'NA',
    [string]$MainFrictionDriver = 'unknown',
    [string]$NextImprovement = 'tbd',
    [string]$LogPath = '',
    [string]$SummaryLogPath = '',
    [bool]$RefreshRag = $true,
    [string]$RagBuildScriptPath = '.github/agents/build-rag-graph.ps1',
    [string]$RagOutputDir = '.mastermind',
    [bool]$ValidateRagAfterRefresh = $true,
    [string]$RagValidatorScriptPath = '.github/agents/validate-rag-graph.ps1',
    [bool]$IncludeGitChangedPathsInRagRefresh = $true,
    [string[]]$AdditionalRagChangedPaths = @(),
    [bool]$EnforceRagKnowledgeCoverage = $true,
    [bool]$RunSkillPreflightGate = $true,
    [bool]$EnforceSkillPreflightGate = $false,
    [string]$SkillPreflightGateScriptPath = '.github/agents/evaluate-skill-preflight-gate.ps1',
    [string]$SkillPreflightGateLogPath = '',
    [bool]$EnforceRagWorkflowPhaseCoverage = $true,
    [string]$QueryTelemetryPath = '',
    [string[]]$RequiredRagWorkflowPhases = @('analysis', 'implementation', 'review'),
    [bool]$GenerateUserDocumentation = $true,
    [string]$UserDocumentationScriptPath = '.github/agents/generate-workflow-user-docs.ps1',
    [string]$UserDocumentationOutputDir = 'docs',
    [bool]$EnforceUserDocumentationGenerated = $true,
    [bool]$GenerateWikiExport = $true,
    [string]$WikiExportScriptPath = '.github/agents/export-workflow-docs.ps1',
    [string]$WikiExportOutputDir = 'docs/wiki-pack',
    [bool]$EnforceWikiExportGenerated = $true,
    [bool]$AutoIngestRepeatedFrictionDecision = $true,
    [int]$FrictionLookbackIterations = 6,
    [int]$FrictionMinOccurrences = 2,
    [int]$FrictionExtendedAnalysisMinOccurrences = 3,
    [string[]]$ExcludedFrictionDriversForAutoIngest = @('unknown', 'none'),
    [bool]$RequireKnownSolutionForAutoIngest = $true,
    [string[]]$UnresolvedImprovementMarkersForAutoIngest = @('tbd', 'unknown', 'todo', 'investigate', 'investigation', 'n/a', 'na'),
    [string]$RagDecisionIngestScriptPath = '.github/agents/rag/rag-ingest-decision.ps1',
    [ValidateSet('quiet', 'normal', 'diagnostic')]
    [string]$OutputMode = 'quiet',
    [switch]$VerboseMode,
    [switch]$EnableTranscript,
    [string]$TranscriptPath = '',
    [switch]$Quiet,
    [switch]$Diagnostic,
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $PSScriptRoot 'get-artifact-paths.ps1')
if (-not $LogPath -or -not $SummaryLogPath -or -not $SkillPreflightGateLogPath -or -not $QueryTelemetryPath -or -not $TranscriptPath) {
    $_ap = Get-ArtifactPaths -ProjectRoot (Resolve-Path (Join-Path $PSScriptRoot '../..'))
    if (-not $LogPath) { $LogPath = $_ap['workflow_metrics_log'] }
    if (-not $SummaryLogPath) { $SummaryLogPath = $_ap['workflow_summary_log'] }
    if (-not $SkillPreflightGateLogPath) { $SkillPreflightGateLogPath = $_ap['skill_preflight_gate_log'] }
    if (-not $QueryTelemetryPath) { $QueryTelemetryPath = $_ap['query_telemetry'] }
    if (-not $TranscriptPath) { $TranscriptPath = $_ap['finalize_transcript'] }
}
. (Join-Path $scriptDir 'workflow-output.ps1')
. (Join-Path $scriptDir 'workflow-metrics-core.ps1')
. (Join-Path $scriptDir 'workflow-friction-trigger.ps1')
. (Join-Path $scriptDir 'workflow-metrics-finalize.ps1')

function Parse-SkillMapKeys {
    param([string]$Map)

    $result = New-Object System.Collections.Generic.List[string]
    $seen = @{}

    if ([string]::IsNullOrWhiteSpace($Map) -or [string]$Map -eq 'NA') {
        return @($result.ToArray())
    }

    foreach ($entry in @(([string]$Map) -split '\|')) {
        if ([string]::IsNullOrWhiteSpace($entry)) {
            continue
        }

        $parts = @($entry -split ':', 2)
        if ($parts.Count -lt 2) {
            continue
        }

        $skillName = ([string]$parts[0]).Trim()
        if ([string]::IsNullOrWhiteSpace($skillName)) {
            continue
        }

        if (-not $seen.ContainsKey($skillName)) {
            $seen[$skillName] = $true
            $result.Add($skillName)
        }
    }

    return @($result.ToArray())
}

function Merge-SkillUsageMapWithRequired {
    param(
        [string]$Map,
        [string[]]$RequiredSkills
    )

    $mergedEntries = New-Object System.Collections.Generic.List[string]
    $seen = @{}

    foreach ($entry in @(([string]$Map) -split '\|')) {
        if ([string]::IsNullOrWhiteSpace($entry)) {
            continue
        }

        $parts = @($entry -split ':', 2)
        if ($parts.Count -lt 2) {
            continue
        }

        $skillName = ([string]$parts[0]).Trim()
        $skillCount = ([string]$parts[1]).Trim()
        if ([string]::IsNullOrWhiteSpace($skillName) -or [string]::IsNullOrWhiteSpace($skillCount)) {
            continue
        }

        if (-not $seen.ContainsKey($skillName)) {
            $seen[$skillName] = $true
            $mergedEntries.Add("${skillName}:$skillCount")
        }
    }

    foreach ($requiredSkill in @($RequiredSkills)) {
        if ([string]::IsNullOrWhiteSpace([string]$requiredSkill)) {
            continue
        }

        $requiredName = ([string]$requiredSkill).Trim()
        if (-not $seen.ContainsKey($requiredName)) {
            $seen[$requiredName] = $true
            $mergedEntries.Add("${requiredName}:1")
        }
    }

    if ($mergedEntries.Count -le 0) {
        return 'NA'
    }

    return (@($mergedEntries.ToArray()) -join '|')
}

$resolvedOutputMode = Resolve-WorkflowOutputMode -OutputMode $OutputMode -Quiet:$Quiet -Diagnostic:$Diagnostic
if ($VerboseMode -and $resolvedOutputMode -ne 'diagnostic') {
    $resolvedOutputMode = 'diagnostic'
}

$IterationId = Normalize-WorkflowIterationId -IterationId $IterationId

$completed = [Math]::Max($CompletedTasks, 1)
$userTurns = [Math]::Max($AllUserTurnsInIteration, 1)
$allValidationRuns = [Math]::Max($AllValidationRuns, 1)

$wfiNumerator = $ReworkLoops + $FailedValidations + $BlockedTasks + $UserClarificationTurns + $BehaviorCorrectionEvents
$wfiRaw = Get-SafeDiv $wfiNumerator $completed

$ucaRaw = Get-SafeDiv ($UserClarificationTurns + $BehaviorCorrectionEvents) $userTurns
$fpyRaw = Get-SafeDiv $TasksCompletedWithoutReopen $completed
$vprRaw = Get-SafeDiv $PassedValidationRuns $allValidationRuns
$ptiRaw = Get-SafeDiv $PremiumTokensTotal $completed
$pfrRaw = Get-SafeDiv $PreflightChecksPassed ([Math]::Max($PreflightChecksTotal, 1))
$srrRaw = Get-SafeDiv $SkillsRejectedTotal ([Math]::Max($SkillsUsedTotal, 1))

$ptbKnown = $false
$ptbRaw = 0.0
if ($PremiumUsagePercent -ge 0) {
    $ptbKnown = $true
    $ptbRaw = Get-SafeDiv $PremiumUsagePercent 100
}
elseif ($MonthlyPremiumTokenBudget -gt 0) {
    $ptbKnown = $true
    $ptbRaw = Get-SafeDiv $PremiumTokensMonthToDate $MonthlyPremiumTokenBudget
}

$mtcrKnown = ($MonthlyPremiumTokenBudget -gt 0 -and $AvgPremiumTokensPerIteration -gt 0)
$mtcr = if ($mtcrKnown) { [Math]::Floor((($MonthlyPremiumTokenBudget - $PremiumTokensMonthToDate) / [double]$AvgPremiumTokensPerIteration)) } else { 'NA' }

$prbKnown = $false
$prbRaw = 0.0
if ($PremiumRequestsUsagePercent -ge 0) {
    $prbKnown = $true
    $prbRaw = Get-SafeDiv $PremiumRequestsUsagePercent 100
}
elseif ($MonthlyPremiumRequestsBudget -gt 0) {
    $prbKnown = $true
    $prbRaw = Get-SafeDiv $PremiumRequestsUsed $MonthlyPremiumRequestsBudget
}

$hasPsTouchedForTelemetry = $false
foreach ($changedPath in @($AdditionalRagChangedPaths)) {
    if ($null -eq $changedPath) {
        continue
    }

    $pathValue = [string]$changedPath
    if ([string]::IsNullOrWhiteSpace($pathValue)) {
        continue
    }

    if ($pathValue.EndsWith('.ps1', [System.StringComparison]::OrdinalIgnoreCase)) {
        $hasPsTouchedForTelemetry = $true
        break
    }
}

$requiredPowerShellSkills = @('powershell-executor', 'powershell-strict-mode')
if ($hasPsTouchedForTelemetry) {
    $currentSkillKeys = @(Parse-SkillMapKeys -Map $SkillsUsageMap)
    $missingRequiredSkills = @($requiredPowerShellSkills | Where-Object { $_ -notin $currentSkillKeys })

    if ($missingRequiredSkills.Count -gt 0) {
        $SkillsUsageMap = Merge-SkillUsageMapWithRequired -Map $SkillsUsageMap -RequiredSkills $requiredPowerShellSkills
        $updatedSkillKeys = @(Parse-SkillMapKeys -Map $SkillsUsageMap)
        $SkillsUsedTotal = [Math]::Max($SkillsUsedTotal, $updatedSkillKeys.Count)
    }
}

$metricData = @{
    Date = $Date
    IterationId = $IterationId
    Domain = $Domain
    CompletedTasks = $CompletedTasks
    ReworkLoops = $ReworkLoops
    FailedValidations = $FailedValidations
    BlockedTasks = $BlockedTasks
    UserClarificationTurns = $UserClarificationTurns
    BehaviorCorrectionEvents = $BehaviorCorrectionEvents
    AllUserTurnsInIteration = $AllUserTurnsInIteration
    WfiRaw = $wfiRaw
    UcaRaw = $ucaRaw
    TasksCompletedWithoutReopen = $TasksCompletedWithoutReopen
    FpyRaw = $fpyRaw
    PassedValidationRuns = $PassedValidationRuns
    AllValidationRuns = $AllValidationRuns
    VprRaw = $vprRaw
    PremiumTokensTotal = $PremiumTokensTotal
    PremiumTokensMonthToDate = $PremiumTokensMonthToDate
    MonthlyPremiumTokenBudget = $MonthlyPremiumTokenBudget
    AvgPremiumTokensPerIteration = $AvgPremiumTokensPerIteration
    PtiRaw = $ptiRaw
    PtbKnown = $ptbKnown
    PtbRaw = $ptbRaw
    PremiumRequestsUsed = $PremiumRequestsUsed
    MonthlyPremiumRequestsBudget = $MonthlyPremiumRequestsBudget
    PrbKnown = $prbKnown
    PrbRaw = $prbRaw
    PreflightChecksPassed = $PreflightChecksPassed
    PreflightChecksTotal = $PreflightChecksTotal
    PfrRaw = $pfrRaw
    SkillsUsedTotal = $SkillsUsedTotal
    SkillsRejectedTotal = $SkillsRejectedTotal
    SrrRaw = $srrRaw
    SkillsUsageMap = $SkillsUsageMap
    SkillsRejectedMap = $SkillsRejectedMap
    SkillRejectionNotes = $SkillRejectionNotes
    Mtcr = $mtcr
    MainFrictionDriver = $MainFrictionDriver
    NextImprovement = $NextImprovement
}

Invoke-WorkflowFinalize -Config @{
    IterationId = $IterationId
    Date = $Date
    Domain = $Domain
    MetricData = $metricData
    LogPath = $LogPath
    SummaryLogPath = $SummaryLogPath
    DryRun = [bool]$DryRun
    RefreshRag = $RefreshRag
    GenerateUserDocumentation = $GenerateUserDocumentation
    UserDocumentationScriptPath = $UserDocumentationScriptPath
    UserDocumentationOutputDir = $UserDocumentationOutputDir
    EnforceUserDocumentationGenerated = $EnforceUserDocumentationGenerated
    GenerateWikiExport = $GenerateWikiExport
    WikiExportScriptPath = $WikiExportScriptPath
    WikiExportOutputDir = $WikiExportOutputDir
    EnforceWikiExportGenerated = $EnforceWikiExportGenerated
    EnforceRagWorkflowPhaseCoverage = $EnforceRagWorkflowPhaseCoverage
    QueryTelemetryPath = $QueryTelemetryPath
    RequiredRagWorkflowPhases = $RequiredRagWorkflowPhases
    AdditionalRagChangedPaths = $AdditionalRagChangedPaths
    AutoIngestRepeatedFrictionDecision = $AutoIngestRepeatedFrictionDecision
    MainFrictionDriver = $MainFrictionDriver
    NextImprovement = $NextImprovement
    FrictionLookbackIterations = $FrictionLookbackIterations
    FrictionMinOccurrences = $FrictionMinOccurrences
    FrictionExtendedAnalysisMinOccurrences = $FrictionExtendedAnalysisMinOccurrences
    ExcludedFrictionDriversForAutoIngest = $ExcludedFrictionDriversForAutoIngest
    RequireKnownSolutionForAutoIngest = $RequireKnownSolutionForAutoIngest
    UnresolvedImprovementMarkersForAutoIngest = $UnresolvedImprovementMarkersForAutoIngest
    RagDecisionIngestScriptPath = $RagDecisionIngestScriptPath
    RagOutputDir = $RagOutputDir
    RagBuildScriptPath = $RagBuildScriptPath
    ValidateRagAfterRefresh = $ValidateRagAfterRefresh
    RagValidatorScriptPath = $RagValidatorScriptPath
    IncludeGitChangedPathsInRagRefresh = $IncludeGitChangedPathsInRagRefresh
    EnforceRagKnowledgeCoverage = $EnforceRagKnowledgeCoverage
    RunSkillPreflightGate = $RunSkillPreflightGate
    EnforceSkillPreflightGate = $EnforceSkillPreflightGate
    SkillPreflightGateScriptPath = $SkillPreflightGateScriptPath
    SkillPreflightGateLogPath = $SkillPreflightGateLogPath
    OutputMode = $resolvedOutputMode
    EnableTranscript = [bool]$EnableTranscript
    TranscriptPath = $TranscriptPath
}
