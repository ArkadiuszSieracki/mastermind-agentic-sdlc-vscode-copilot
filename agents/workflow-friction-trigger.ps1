Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'get-artifact-paths.ps1')

function Convert-PercentTextToNumber {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return 0.0
    }

    $normalized = $Value.Replace('%', '').Trim().Replace(',', '.')
    $parsed = 0.0
    if ([double]::TryParse($normalized, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) {
        return $parsed
    }

    return 0.0
}

function Build-ExtendedFrictionAnalysis {
    param(
        [object[]]$MatchingRows,
        [string]$MainFrictionDriver,
        [string]$Domain,
        [string]$NextImprovement
    )

    if ($null -eq $MatchingRows -or $MatchingRows.Count -eq 0) {
        return ''
    }

    $ordered = @($MatchingRows | Sort-Object -Property date)
    $firstDate = [string]$ordered[0].date
    $lastDate = [string]$ordered[-1].date

    $wfiValues = @($ordered | ForEach-Object { Convert-PercentTextToNumber -Value ([string]$_.wfi) })
    $vprValues = @($ordered | ForEach-Object { Convert-PercentTextToNumber -Value ([string]$_.vpr) })
    $pfrValues = @($ordered | ForEach-Object { Convert-PercentTextToNumber -Value ([string]$_.pfr) })
    $srrValues = @($ordered | ForEach-Object { Convert-PercentTextToNumber -Value ([string]$_.srr) })

    $avgWfi = if ($wfiValues.Count -gt 0) { [Math]::Round((($wfiValues | Measure-Object -Average).Average), 2) } else { 0.0 }
    $avgVpr = if ($vprValues.Count -gt 0) { [Math]::Round((($vprValues | Measure-Object -Average).Average), 2) } else { 0.0 }
    $avgPfr = if ($pfrValues.Count -gt 0) { [Math]::Round((($pfrValues | Measure-Object -Average).Average), 2) } else { 0.0 }
    $avgSrr = if ($srrValues.Count -gt 0) { [Math]::Round((($srrValues | Measure-Object -Average).Average), 2) } else { 0.0 }

    return "Analysis: repeated friction '$MainFrictionDriver' in domain '$Domain' persisted across $($ordered.Count) iterations ($firstDate -> $lastDate). Avg metrics: WFI=$avgWfi%, VPR=$avgVpr%, PFR=$avgPfr%, SRR=$avgSrr%. Resolution used: $NextImprovement."
}

function ConvertTo-Slug {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return ''
    }

    $slug = ($Value.ToLowerInvariant() -replace '[^a-z0-9\-_/]+', '-') -replace '-{2,}', '-'
    return $slug.Trim('-')
}

function Get-RepeatedFrictionTrigger {
    param(
        [string]$SummaryLogPath,
        [string]$Domain,
        [string]$MainFrictionDriver,
        [string]$NextImprovement,
        [int]$LookbackIterations = 6,
        [int]$MinOccurrences = 2,
        [int]$ExtendedAnalysisMinOccurrences = 3,
        [string[]]$ExcludedFrictionDrivers = @('unknown', 'none'),
        [bool]$RequireKnownSolution = $true,
        [string[]]$UnresolvedImprovementMarkers = @('tbd', 'unknown', 'todo', 'investigate', 'investigation', 'n/a', 'na')
    )

    if ([string]::IsNullOrWhiteSpace($MainFrictionDriver)) {
        return [PSCustomObject]@{ should_trigger = $false; occurrences = 0 }
    }

    $friction = [string]$MainFrictionDriver
    $normalizedFriction = $friction.Trim().ToLowerInvariant()
    $excluded = @($ExcludedFrictionDrivers | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.Trim().ToLowerInvariant() })
    if ($excluded -contains $normalizedFriction) {
        return [PSCustomObject]@{ should_trigger = $false; occurrences = 0 }
    }

    if ($RequireKnownSolution) {
        if ([string]::IsNullOrWhiteSpace($NextImprovement)) {
            return [PSCustomObject]@{ should_trigger = $false; occurrences = 0 }
        }

        $normalizedImprovement = $NextImprovement.Trim().ToLowerInvariant()
        $markers = @($UnresolvedImprovementMarkers | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.Trim().ToLowerInvariant() })
        if ($markers -contains $normalizedImprovement) {
            return [PSCustomObject]@{ should_trigger = $false; occurrences = 0 }
        }
    }

    if (-not (Test-Path $SummaryLogPath)) {
        return [PSCustomObject]@{ should_trigger = $false; occurrences = 0 }
    }

    $rows = @(Import-Csv -Path $SummaryLogPath)
    if ($rows.Count -eq 0) {
        return [PSCustomObject]@{ should_trigger = $false; occurrences = 0 }
    }

    $lookbackRows = @($rows | Select-Object -Last ([Math]::Max($LookbackIterations, 1)))
    $matchingRows = @($lookbackRows | Where-Object {
            ([string]$_.domain) -eq $Domain -and ([string]$_.main_friction_driver) -eq $friction
        })
    $occurrences = $matchingRows.Count

    return [PSCustomObject]@{
        should_trigger = ($occurrences -ge [Math]::Max($MinOccurrences, 2))
        occurrences = $occurrences
        requires_extended_analysis = ($occurrences -ge [Math]::Max($ExtendedAnalysisMinOccurrences, 2))
        matching_rows = @($matchingRows)
    }
}

function Invoke-RepeatedFrictionDecisionTrigger {
    param(
        [string]$ProjectRoot,
        [string]$DecisionIngestScriptPath,
        [string]$RagOutputDir,
        [string]$Domain,
        [string]$MainFrictionDriver,
        [string]$NextImprovement,
        [string]$IterationId,
        [string]$Date,
        [int]$Occurrences,
        [string]$ExtendedAnalysis = ''
    )

    if (-not (Test-Path $DecisionIngestScriptPath)) {
        throw "Decision ingest script not found: $DecisionIngestScriptPath"
    }

    $domainSlug = ConvertTo-Slug -Value $Domain
    $frictionSlug = ConvertTo-Slug -Value $MainFrictionDriver
    if ([string]::IsNullOrWhiteSpace($domainSlug)) { $domainSlug = 'general' }
    if ([string]::IsNullOrWhiteSpace($frictionSlug)) { $frictionSlug = 'unknown' }

    $decisionId = "friction-$domainSlug-$frictionSlug"
    $decisionTitle = "Repeated friction detected: $MainFrictionDriver"
    $decisionSummary = "Friction driver '$MainFrictionDriver' appeared $Occurrences times in recent workflow iterations for domain '$Domain'. Recommended improvement: $NextImprovement. Triggered at iteration '$IterationId' on $Date."
    if (-not [string]::IsNullOrWhiteSpace($ExtendedAnalysis)) {
        $decisionSummary = "$decisionSummary $ExtendedAnalysis"
    }

    $_paths = Get-ArtifactPaths -ProjectRoot $ProjectRoot
    $resultRaw = & $DecisionIngestScriptPath -ProjectRoot $ProjectRoot -Id $decisionId -Title $decisionTitle -Summary $decisionSummary -Domain $Domain -Status 'accepted' -Date $Date -Tags @('workflow', 'friction', 'auto-trigger', 'pester', 'regression-guard') -Files @($_paths['workflow_summary_log'], $_paths['workflow_metrics_log'], '.github/agents/log-workflow-metrics.ps1') -RefreshRag:$false -RagOutputDir $RagOutputDir -EmitJson
    $result = $resultRaw | ConvertFrom-Json
    $decisionPath = ([string]$result.file).Replace('\\', '/')

    if ($decisionPath -match '^.:/') {
        $rootNormalized = ((Resolve-Path $ProjectRoot).Path).Replace('\\', '/')
        if ($decisionPath.StartsWith($rootNormalized, [System.StringComparison]::OrdinalIgnoreCase)) {
            $decisionPath = $decisionPath.Substring($rootNormalized.Length).TrimStart('/')
        }
    }

    return [PSCustomObject]@{
        decision_id = $decisionId
        decision_path = $decisionPath
    }
}
