Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $scriptDir 'workflow-output.ps1')
. (Join-Path $scriptDir 'get-artifact-paths.ps1')

function Get-SafeDiv {
    param(
        [double]$Numerator,
        [double]$Denominator
    )

    if ($Denominator -le 0) {
        return 0.0
    }

    return ($Numerator / $Denominator)
}

function Round2 {
    param([double]$Value)
    return [Math]::Round($Value, 2, [MidpointRounding]::AwayFromZero)
}

function Format2 {
    param(
        [double]$Value,
        [System.Globalization.CultureInfo]$Culture
    )

    return (Round2 $Value).ToString('0.00', $Culture)
}

function FormatPercent {
    param(
        [double]$Ratio,
        [System.Globalization.CultureInfo]$Culture
    )

    return ((Round2 ($Ratio * 100.0)).ToString('0.00', $Culture) + '%')
}

function Normalize-WorkflowIterationId {
    param(
        [string]$IterationId,
        [datetime]$Now = (Get-Date)
    )

    $fallback = 'auto-' + $Now.ToString('yyyyMMdd-HHmmss')
    if ([string]::IsNullOrWhiteSpace([string]$IterationId)) {
        return $fallback
    }

    $normalized = ([string]$IterationId).Trim().ToLowerInvariant()
    $normalized = $normalized -replace '[^a-z0-9-]+', '-'
    $normalized = $normalized -replace '-{2,}', '-'
    $normalized = $normalized.Trim('-')

    if ([string]::IsNullOrWhiteSpace($normalized)) {
        return $fallback
    }

    return $normalized
}

function New-WorkflowMetricRows {
    param(
        [hashtable]$Data,
        [System.Globalization.CultureInfo]$Culture
    )

    $monthlyBudgetOut = if ($Data.MonthlyPremiumTokenBudget -gt 0) { $Data.MonthlyPremiumTokenBudget } else { 'NA' }
    $avgPremiumOut = if ($Data.AvgPremiumTokensPerIteration -gt 0) { $Data.AvgPremiumTokensPerIteration } else { 'NA' }
    $ptbOut = if ($Data.PtbKnown) { FormatPercent -Ratio $Data.PtbRaw -Culture $Culture } else { 'NA' }
    $monthlyRequestsBudgetOut = if ($Data.MonthlyPremiumRequestsBudget -gt 0) { $Data.MonthlyPremiumRequestsBudget } else { 'NA' }
    $prbOut = if ($Data.PrbKnown) { FormatPercent -Ratio $Data.PrbRaw -Culture $Culture } else { 'NA' }

    $row = [PSCustomObject][ordered]@{
        date = $Data.Date
        iteration_id = $Data.IterationId
        domain = $Data.Domain
        completed_tasks = $Data.CompletedTasks
        rework_loops = $Data.ReworkLoops
        failed_validations = $Data.FailedValidations
        blocked_tasks = $Data.BlockedTasks
        user_clarification_turns = $Data.UserClarificationTurns
        behavior_correction_events = $Data.BehaviorCorrectionEvents
        all_user_turns_in_iteration = $Data.AllUserTurnsInIteration
        wfi = (FormatPercent -Ratio $Data.WfiRaw -Culture $Culture)
        uca = (FormatPercent -Ratio $Data.UcaRaw -Culture $Culture)
        tasks_completed_without_reopen = $Data.TasksCompletedWithoutReopen
        fpy = (FormatPercent -Ratio $Data.FpyRaw -Culture $Culture)
        passed_validation_runs = $Data.PassedValidationRuns
        all_validation_runs = $Data.AllValidationRuns
        vpr = (FormatPercent -Ratio $Data.VprRaw -Culture $Culture)
        premium_tokens_total = $Data.PremiumTokensTotal
        premium_tokens_month_to_date = $Data.PremiumTokensMonthToDate
        monthly_premium_token_budget = $monthlyBudgetOut
        avg_premium_tokens_per_iteration = $avgPremiumOut
        pti = (Format2 -Value $Data.PtiRaw -Culture $Culture)
        ptb = $ptbOut
        premium_requests_used = $Data.PremiumRequestsUsed
        monthly_premium_requests_budget = $monthlyRequestsBudgetOut
        prb = $prbOut
        preflight_checks_passed = $Data.PreflightChecksPassed
        preflight_checks_total = $Data.PreflightChecksTotal
        pfr = (FormatPercent -Ratio $Data.PfrRaw -Culture $Culture)
        skills_used_total = $Data.SkillsUsedTotal
        skills_rejected_total = $Data.SkillsRejectedTotal
        srr = (FormatPercent -Ratio $Data.SrrRaw -Culture $Culture)
        skills_usage_map = $Data.SkillsUsageMap
        skills_rejected_map = $Data.SkillsRejectedMap
        skill_rejection_notes = $Data.SkillRejectionNotes
        mtcr = $Data.Mtcr
        main_friction_driver = $Data.MainFrictionDriver
        next_improvement = $Data.NextImprovement
    }

    $summaryText = "WFI $($row.wfi) | VPR $($row.vpr) | FPY $($row.fpy) | PFR $($row.pfr) | SRR $($row.srr) | tarcie=$($Data.MainFrictionDriver) | next=$($Data.NextImprovement)"

    $summaryRow = [PSCustomObject][ordered]@{
        date = $Data.Date
        iteration_id = $Data.IterationId
        domain = $Data.Domain
        short_report = $summaryText
        wfi = $row.wfi
        vpr = $row.vpr
        fpy = $row.fpy
        pfr = $row.pfr
        srr = $row.srr
        prb = $row.prb
        main_friction_driver = $Data.MainFrictionDriver
        next_improvement = $Data.NextImprovement
    }

    return [PSCustomObject]@{
        row = $row
        summaryRow = $summaryRow
        summaryText = $summaryText
    }
}

function Append-CsvRecord {
    param(
        [string]$Path,
        [string[]]$CsvLines
    )

    $dir = Split-Path -Path $Path -Parent
    if (-not [string]::IsNullOrWhiteSpace($dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    if (-not (Test-Path -Path $Path)) {
        Set-Content -Path $Path -Value $CsvLines -Encoding UTF8
    }
    else {
        $dataLine = $CsvLines[1]
        $fields = $dataLine -split '","'
        if ($fields.Count -ge 2) {
            $iterationId = $fields[1].TrimStart('"').TrimEnd('"')
            $existing = Get-Content -Path $Path -Encoding UTF8
            $existingData = @($existing | Select-Object -Skip 1)  # pomij header
            $alreadyExists = @($existingData | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and $_.Contains('"' + $iterationId + '"') })
            if ($alreadyExists.Count -gt 0) {
                return
            }
        }
        Add-Content -Path $Path -Value $CsvLines[1] -Encoding UTF8
    }
}

function Get-GitChangedPathsForRagRefresh {
    param([string]$ResolvedRoot)

    $gitOutput = @()
    Push-Location $ResolvedRoot
    try {
        $gitOutput = @(git status --porcelain 2>$null)
    }
    catch {
        return @()
    }
    finally {
        Pop-Location
    }

    $paths = New-Object System.Collections.Generic.List[string]
    foreach ($line in $gitOutput) {
        if ([string]::IsNullOrWhiteSpace($line) -or $line.Length -lt 4) { continue }
        $rawPath = $line.Substring(3).Trim()
        if ($rawPath.Contains(' -> ')) {
            foreach ($part in $rawPath.Split(' -> ')) {
                if (-not [string]::IsNullOrWhiteSpace($part)) {
                    $paths.Add($part.Replace('\\', '/'))
                }
            }
            continue
        }

        $paths.Add($rawPath.Replace('\\', '/'))
    }

    return @($paths | Select-Object -Unique)
}

function Get-RagFinalizationChangedPaths {
    param(
        [string]$ResolvedRoot,
        [bool]$IncludeGitChangedPaths,
        [string[]]$AdditionalChangedPaths
    )

    $result = New-Object System.Collections.Generic.List[string]
    $_paths = Get-ArtifactPaths -ProjectRoot $ResolvedRoot
    $always = @(
        $_paths['workflow_metrics_log'],
        $_paths['workflow_summary_log']
    )
        $absRoot = $ResolvedRoot.Replace('\', '/').TrimEnd('/')
        foreach ($p in $always) {
            if (-not [string]::IsNullOrWhiteSpace([string]$p)) {
                $absP = ([string]$p).Replace('\', '/')
                if ($absP.StartsWith($absRoot + '/', [System.StringComparison]::OrdinalIgnoreCase)) {
                    $result.Add($absP.Substring($absRoot.Length + 1))
                } else {
                    $result.Add($absP)
                }
            }
        }

    foreach ($p in @($AdditionalChangedPaths)) {
        if (-not [string]::IsNullOrWhiteSpace($p)) {
            $result.Add($p.Replace('\\', '/'))
        }
    }

    if ($IncludeGitChangedPaths) {
        $gitPaths = Get-GitChangedPathsForRagRefresh -ResolvedRoot $ResolvedRoot
        foreach ($p in $gitPaths) {
            $normalized = $p.Replace('\\', '/')
            if (
                $normalized -match '^\.mastermind/decisions/.*\.json$' -or
                $normalized -match '^\.mastermind/workflow-(metrics-log|summary-log)\.csv$' -or
                $normalized -match '^\.mastermind/workflow-chat-log\.jsonl$' -or
                $normalized -match '\.(ts|tsx|js|jsx|cs|py|feature)$'
            ) {
                $result.Add($normalized)
            }
        }
    }

    return @($result | Select-Object -Unique)
}

function Get-RagKnowledgeCoverage {
    param([string[]]$ChangedPaths)

    $normalized = @($ChangedPaths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.Replace('\\', '/') })
    $hasCode = @($normalized | Where-Object { $_ -match '\.(ts|tsx|js|jsx|cs|py|feature)$' }).Count -gt 0
    $hasDecision = @($normalized | Where-Object { $_ -match '^\.mastermind/decisions/.*\.json$' }).Count -gt 0
    $hasChat = @($normalized | Where-Object { $_ -match '^\.mastermind/workflow-summary-log\.csv$' -or $_ -match '^\.mastermind/workflow-chat-log\.jsonl$' }).Count -gt 0
    $hasStats = @($normalized | Where-Object { $_ -match '^\.mastermind/workflow-metrics-log\.csv$' }).Count -gt 0

    $matchedCategories = 0
    if ($hasCode) { $matchedCategories += 1 }
    if ($hasDecision) { $matchedCategories += 1 }
    if ($hasChat) { $matchedCategories += 1 }
    if ($hasStats) { $matchedCategories += 1 }

    return [PSCustomObject]@{
        has_code = $hasCode
        has_decision = $hasDecision
        has_chat = $hasChat
        has_stats = $hasStats
        matched_categories = $matchedCategories
    }
}

function Get-RagWorkflowPhaseCoverage {
    param(
        [string]$QueryTelemetryPath,
        [string]$Date,
        [string[]]$RequiredPhases
    )

    if (-not (Test-Path $QueryTelemetryPath)) {
        return [PSCustomObject]@{
            seen_phases = @()
            missing_phases = @($RequiredPhases)
        }
    }

    $rows = @(Import-Csv -Path $QueryTelemetryPath)
    $rowsOnDate = @($rows | Where-Object {
            if ([string]::IsNullOrWhiteSpace([string]$_.date)) { return $false }
            try {
                return ([datetime]$_.date).ToString('yyyy-MM-dd') -eq $Date
            }
            catch { return $false }
        })

    $seen = @($rowsOnDate | ForEach-Object {
            if ([string]::IsNullOrWhiteSpace([string]$_.workflow_phase)) { 'analysis' } else { [string]$_.workflow_phase }
        } | Select-Object -Unique)
    $missing = @($RequiredPhases | Where-Object { $seen -notcontains $_ })

    return [PSCustomObject]@{
        seen_phases = $seen
        missing_phases = $missing
    }
}

function Invoke-RagPhaseCoverageGate {
    param(
        [string]$QueryTelemetryPath,
        [string]$Date,
        [string[]]$RequiredPhases
    )

    $coverage = Get-RagWorkflowPhaseCoverage -QueryTelemetryPath $QueryTelemetryPath -Date $Date -RequiredPhases $RequiredPhases
    if (@($coverage.missing_phases).Count -gt 0) {
        throw ("RAG phase coverage gate failed for date $Date. Missing workflow phases: " + ($coverage.missing_phases -join ', '))
    }
}

function Invoke-RagRefreshValidation {
    param(
        [string]$RagBuildScriptPath,
        [string]$RagOutputDir,
        [bool]$ValidateRagAfterRefresh,
        [string]$RagValidatorScriptPath,
        [string]$IterationId = '',
        [bool]$IncludeGitChangedPaths = $true,
        [string[]]$AdditionalChangedPaths = @(),
        [bool]$EnforceKnowledgeCoverage = $true,
        [ValidateSet('quiet', 'normal', 'diagnostic')]
        [string]$OutputMode = 'quiet'
    )

    $resolvedRoot = (Resolve-Path '.').Path
    $changedPaths = @()
    $validatorMode = if ($ValidateRagAfterRefresh) { 'validate' } else { 'skip' }

    try {
        if (-not (Test-Path -Path $RagBuildScriptPath)) {
            throw "RAG refresh requested but script not found: $RagBuildScriptPath"
        }

        $changedPaths = Get-RagFinalizationChangedPaths -ResolvedRoot $resolvedRoot -IncludeGitChangedPaths $IncludeGitChangedPaths -AdditionalChangedPaths $AdditionalChangedPaths

        if ($EnforceKnowledgeCoverage) {
            $coverage = Get-RagKnowledgeCoverage -ChangedPaths $changedPaths
            if ($coverage.matched_categories -le 0) {
                throw 'RAG finalization blocked: no changed paths from knowledge categories (code/decision/chat/stats).'
            }
        }

        Write-WorkflowDiagnostic -OutputMode $OutputMode -Message "RAG refresh start: iteration=$IterationId, build_mode=incremental, changed_paths=$(@($changedPaths).Count), validator_mode=$validatorMode"

        $refreshResultRaw = & $RagBuildScriptPath -ProjectRoot '.' -OutputDir $RagOutputDir -Incremental -ChangedPaths $changedPaths -EmitJson -OutputMode $OutputMode
        if (-not [string]::IsNullOrWhiteSpace($refreshResultRaw)) {
            try {
                $refreshResult = $refreshResultRaw | ConvertFrom-Json
                if ($refreshResult.mode -eq 'fallback-full-required') {
                    throw [string]$refreshResult.recommendation
                }
            }
            catch {
                if ($_.Exception.Message -like '*fallback-full-required*' -or $_.Exception.Message -like '*Incremental build cannot proceed*') {
                    throw
                }
            }
        }

        if ($ValidateRagAfterRefresh) {
            if (-not (Test-Path -Path $RagValidatorScriptPath)) {
                throw "RAG validator script not found: $RagValidatorScriptPath"
            }

            Write-WorkflowDiagnostic -OutputMode $OutputMode -Message "RAG refresh validation start: rag_dir=$RagOutputDir"
            & $RagValidatorScriptPath -ProjectRoot '.' -RagDir $RagOutputDir -FailOnPathLikeDomain -FailOnStale | Out-Null
        }

        Write-WorkflowDiagnostic -OutputMode $OutputMode -Message "RAG refresh completed: iteration=$IterationId, rag_dir=$RagOutputDir"
    }
    catch {
        Save-WorkflowDiagnosticBundle -ProjectRoot $resolvedRoot -Operation 'rag-refresh' -IterationId $IterationId -OutputMode $OutputMode -ErrorObject $_ -ChangedPaths $changedPaths -ValidatorMode $validatorMode -BuildMode 'incremental'
        throw
    }
}
