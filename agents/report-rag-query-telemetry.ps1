param(
    [string]$ProjectRoot = '.',
    [string]$TelemetryPath = '',
    [int]$Days = 7,
    [string]$ReferenceDate = '',
    [switch]$EmitJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'get-artifact-paths.ps1')
if (-not $TelemetryPath) {
    $artifactPaths = Get-ArtifactPaths -ProjectRoot (Resolve-Path (Join-Path $PSScriptRoot '../..'))
    if ($artifactPaths.ContainsKey('query_telemetry')) {
        $TelemetryPath = [string]$artifactPaths['query_telemetry']
    }
    elseif ($artifactPaths.ContainsKey('QueryTelemetry')) {
        $TelemetryPath = [string]$artifactPaths['QueryTelemetry']
    }
    else {
        throw 'Artifact path key for query telemetry was not found (expected query_telemetry).'
    }
}

function Get-Num {
    param([object]$Value)
    $text = [string]$Value
    $num = 0.0
    if ([double]::TryParse($text, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$num)) {
        return $num
    }
    return 0.0
}

function Get-Median {
    param([double[]]$Values)
    if ($null -eq $Values -or $Values.Count -eq 0) { return 0.0 }
    $sorted = @($Values | Sort-Object)
    $count = $sorted.Count
    if ($count % 2 -eq 1) { return $sorted[[int]($count / 2)] }
    $left = $sorted[[int](($count / 2) - 1)]
    $right = $sorted[[int]($count / 2)]
    return (($left + $right) / 2.0)
}

function Get-DateSafe {
    param([object]$Value)

    try {
        return [datetime]::Parse([string]$Value, [System.Globalization.CultureInfo]::InvariantCulture)
    }
    catch {
        return [datetime]::MinValue
    }
}

function Get-ReferenceDateNow {
    param([string]$ReferenceDate)

    if ([string]::IsNullOrWhiteSpace($ReferenceDate)) {
        return Get-Date
    }

    try {
        return [datetime]::Parse([string]$ReferenceDate, [System.Globalization.CultureInfo]::InvariantCulture)
    }
    catch {
        throw "Invalid ReferenceDate '$ReferenceDate'. Use a valid InvariantCulture datetime string, e.g. 2026-04-10T23:59:59."
    }
}

function Get-TransparencyRejected {
    param([object]$Value)

    $text = ([string]$Value).Trim().ToLowerInvariant()
    return ($text -eq '1' -or $text -eq 'true' -or $text -eq 'yes')
}

$resolvedRoot = (Resolve-Path $ProjectRoot).Path
$resolvedTelemetry = if ([System.IO.Path]::IsPathRooted($TelemetryPath)) { $TelemetryPath } else { Join-Path $resolvedRoot $TelemetryPath }
if (-not (Test-Path $resolvedTelemetry)) { throw "Missing telemetry file: $resolvedTelemetry" }

$rows = @(Import-Csv -Path $resolvedTelemetry)
if ($rows.Count -eq 0) { throw 'Telemetry file is empty.' }

$rowsSorted = @($rows | Sort-Object { Get-DateSafe $_.date })

$referenceNow = Get-ReferenceDateNow -ReferenceDate $ReferenceDate
$today = $referenceNow.Date
$fromDate = $today.AddDays(-1 * [Math]::Max($Days - 1, 0))
$filtered = @($rowsSorted | Where-Object {
        if ([string]::IsNullOrWhiteSpace([string]$_.date)) { return $false }
        $d = [datetime]::Parse([string]$_.date, [System.Globalization.CultureInfo]::InvariantCulture)
        return $d.Date -ge $fromDate
    })

$uniqueByHash = @($filtered | Group-Object query_hash)
$answerSuccessProxyHits = @($uniqueByHash | Where-Object {
        $g = @($_.Group | Sort-Object { Get-DateSafe $_.date })
        $first = $g[0]
        ($g.Count -eq 1) -and ((Get-Num $first.result_count) -gt 0) -and ((Get-Num $first.actionable_hit) -gt 0)
    }).Count
$answerSuccessProxyRate = if ($uniqueByHash.Count -gt 0) { [Math]::Round(($answerSuccessProxyHits / [double]$uniqueByHash.Count) * 100.0, 2) } else { 0.0 }

$timeToActionableSeconds = @($uniqueByHash | ForEach-Object {
        $g = @($_.Group | Sort-Object { Get-DateSafe $_.date })
        if ($g.Count -eq 0) { return }
        $firstTs = Get-DateSafe $g[0].date
        if ($firstTs -eq [datetime]::MinValue) { return }
        $firstActionable = $g | Where-Object { (Get-Num $_.actionable_hit) -gt 0 } | Select-Object -First 1
        if ($null -eq $firstActionable) { return }
        $actionTs = Get-DateSafe $firstActionable.date
        if ($actionTs -eq [datetime]::MinValue) { return }
        [Math]::Round(($actionTs - $firstTs).TotalSeconds, 2)
    } | Where-Object { $_ -ne $null })

$retryPenaltyAvg = if ($uniqueByHash.Count -gt 0) { [Math]::Round((($uniqueByHash | ForEach-Object { [Math]::Max(@($_.Group).Count - 1, 0) } | Measure-Object -Average).Average), 2) } else { 0.0 }
$retryPenaltyP95 = if ($uniqueByHash.Count -gt 0) {
    $retries = @($uniqueByHash | ForEach-Object { [Math]::Max(@($_.Group).Count - 1, 0) } | Sort-Object)
    $index = [int][Math]::Floor(($retries.Count - 1) * 0.95)
    $retries[$index]
}
else { 0.0 }

$byDay = @($filtered | Group-Object { ([datetime]::Parse([string]$_.date, [System.Globalization.CultureInfo]::InvariantCulture)).ToString('yyyy-MM-dd') } | Sort-Object Name)
$daily = @($byDay | ForEach-Object {
        $groupRows = @($_.Group)
        $count = $groupRows.Count
        $cacheHits = @($groupRows | Where-Object { [string]$_.cache_hit -eq '1' }).Count
        $noResult = @($groupRows | Where-Object { (Get-Num $_.result_count) -le 0 }).Count
        $deterministicCount = @($groupRows | Where-Object { [string]$_.answer_mode -eq 'deterministic' }).Count
        $transparencyBlocked = @($groupRows | Where-Object {
                ([string]$_.transparency_verdict -eq 'block') -or (Get-TransparencyRejected $_.transparency_rejected)
            }).Count

        $avgUsefulness = [Math]::Round((($groupRows | ForEach-Object { Get-Num $_.usefulness_score } | Measure-Object -Average).Average), 2)
        $medianUsefulness = [Math]::Round((Get-Median -Values @($groupRows | ForEach-Object { Get-Num $_.usefulness_score })), 2)
        $avgContextChars = [Math]::Round((($groupRows | ForEach-Object { Get-Num $_.context_chars } | Measure-Object -Average).Average), 2)
        $avgOutputChars = [Math]::Round((($groupRows | ForEach-Object { Get-Num $_.output_chars_generated } | Measure-Object -Average).Average), 2)
        $avgLatency = [Math]::Round((($groupRows | ForEach-Object { Get-Num $_.latency_ms } | Measure-Object -Average).Average), 2)
        $avgWaste = [Math]::Round((($groupRows | ForEach-Object { Get-Num $_.context_waste_ratio } | Measure-Object -Average).Average), 2)
        $avgFreshnessHit = [Math]::Round((($groupRows | ForEach-Object { Get-Num $_.freshness_hit_rate } | Measure-Object -Average).Average), 2)
        $avgDecisionGrounding = [Math]::Round((($groupRows | ForEach-Object { Get-Num $_.decision_grounding_rate } | Measure-Object -Average).Average), 2)

        $cacheRate = if ($count -gt 0) { [Math]::Round(($cacheHits / [double]$count) * 100.0, 2) } else { 0.0 }
        $noResultRate = if ($count -gt 0) { [Math]::Round(($noResult / [double]$count) * 100.0, 2) } else { 0.0 }
        $deterministicRate = if ($count -gt 0) { [Math]::Round(($deterministicCount / [double]$count) * 100.0, 2) } else { 0.0 }
        $transparencyBlockRate = if ($count -gt 0) { [Math]::Round(($transparencyBlocked / [double]$count) * 100.0, 2) } else { 0.0 }
        $benefitIndex = [Math]::Round(($avgUsefulness * 0.6) + ($cacheRate * 0.2) + ((100.0 - $noResultRate) * 0.2), 2)

        [PSCustomObject]@{
            day = $_.Name
            queries = $count
            avg_usefulness_score = $avgUsefulness
            median_usefulness_score = $medianUsefulness
            cache_hit_rate = $cacheRate
            no_result_rate = $noResultRate
            deterministic_rate = $deterministicRate
            transparency_block_rate = $transparencyBlockRate
            avg_context_chars = $avgContextChars
            avg_output_chars_generated = $avgOutputChars
            avg_latency_ms = $avgLatency
            avg_context_waste_ratio = $avgWaste
            avg_freshness_hit_rate = $avgFreshnessHit
            avg_decision_grounding_rate = $avgDecisionGrounding
            rag_benefit_index = $benefitIndex
        }
    })

$byQueryType = @($filtered | Group-Object { if ([string]::IsNullOrWhiteSpace([string]$_.query_type)) { 'general' } else { [string]$_.query_type } } | Sort-Object Name | ForEach-Object {
        $rowsType = @($_.Group)
        $countType = $rowsType.Count
        $noResultType = @($rowsType | Where-Object { (Get-Num $_.result_count) -le 0 }).Count
        [PSCustomObject]@{
            query_type = $_.Name
            queries = $countType
            no_result_rate = if ($countType -gt 0) { [Math]::Round(($noResultType / [double]$countType) * 100.0, 2) } else { 0.0 }
        }
    })

$byWorkflowPhase = @($filtered | Group-Object { if ([string]::IsNullOrWhiteSpace([string]$_.workflow_phase)) { 'analysis' } else { [string]$_.workflow_phase } } | Sort-Object Name | ForEach-Object {
        $rowsPhase = @($_.Group)
        $countPhase = $rowsPhase.Count
        $phaseTransparencyBlocked = @($rowsPhase | Where-Object {
                ([string]$_.transparency_verdict -eq 'block') -or (Get-TransparencyRejected $_.transparency_rejected)
            }).Count
        [PSCustomObject]@{
            workflow_phase = $_.Name
            queries = $countPhase
            avg_usefulness_score = if ($countPhase -gt 0) { [Math]::Round((($rowsPhase | ForEach-Object { Get-Num $_.usefulness_score } | Measure-Object -Average).Average), 2) } else { 0.0 }
            avg_latency_ms = if ($countPhase -gt 0) { [Math]::Round((($rowsPhase | ForEach-Object { Get-Num $_.latency_ms } | Measure-Object -Average).Average), 2) } else { 0.0 }
            transparency_block_rate = if ($countPhase -gt 0) { [Math]::Round(($phaseTransparencyBlocked / [double]$countPhase) * 100.0, 2) } else { 0.0 }
        }
    })

$todayPlusOne = $today.AddDays(1)
$last7From = $today.AddDays(-6)
$prev7From = $today.AddDays(-13)
$prev7To = $today.AddDays(-7)

$last7Daily = @($daily | Where-Object { $d = [datetime]::Parse($_.day, [System.Globalization.CultureInfo]::InvariantCulture); $d -ge $last7From -and $d -lt $todayPlusOne })
$prev7Daily = @($daily | Where-Object { $d = [datetime]::Parse($_.day, [System.Globalization.CultureInfo]::InvariantCulture); $d -ge $prev7From -and $d -lt $prev7To })

$last7Avg = if ($last7Daily.Count -gt 0) { [Math]::Round((($last7Daily | ForEach-Object { Get-Num $_.rag_benefit_index } | Measure-Object -Average).Average), 2) } else { 0.0 }
$prev7Avg = if ($prev7Daily.Count -gt 0) { [Math]::Round((($prev7Daily | ForEach-Object { Get-Num $_.rag_benefit_index } | Measure-Object -Average).Average), 2) } else { 0.0 }
$benefitDelta7d = [Math]::Round(($last7Avg - $prev7Avg), 2)

$totalQueries = @($filtered).Count
$overallTransparencyBlocked = @($filtered | Where-Object {
        ([string]$_.transparency_verdict -eq 'block') -or (Get-TransparencyRejected $_.transparency_rejected)
    }).Count
$overall = [PSCustomObject]@{
    days = $Days
    queries = $totalQueries
    avg_usefulness_score = if ($totalQueries -gt 0) { [Math]::Round((($filtered | ForEach-Object { Get-Num $_.usefulness_score } | Measure-Object -Average).Average), 2) } else { 0.0 }
    cache_hit_rate = if ($totalQueries -gt 0) { [Math]::Round((@($filtered | Where-Object { [string]$_.cache_hit -eq '1' }).Count / [double]$totalQueries) * 100.0, 2) } else { 0.0 }
    no_result_rate = if ($totalQueries -gt 0) { [Math]::Round((@($filtered | Where-Object { (Get-Num $_.result_count) -le 0 }).Count / [double]$totalQueries) * 100.0, 2) } else { 0.0 }
    answer_success_proxy_rate = $answerSuccessProxyRate
    avg_time_to_first_actionable_seconds = if ($timeToActionableSeconds.Count -gt 0) { [Math]::Round((($timeToActionableSeconds | Measure-Object -Average).Average), 2) } else { 0.0 }
    avg_context_waste_ratio = if ($totalQueries -gt 0) { [Math]::Round((($filtered | ForEach-Object { Get-Num $_.context_waste_ratio } | Measure-Object -Average).Average), 2) } else { 0.0 }
    freshness_hit_rate = if ($totalQueries -gt 0) { [Math]::Round((($filtered | ForEach-Object { Get-Num $_.freshness_hit_rate } | Measure-Object -Average).Average), 2) } else { 0.0 }
    decision_grounding_rate = if ($totalQueries -gt 0) { [Math]::Round((($filtered | ForEach-Object { Get-Num $_.decision_grounding_rate } | Measure-Object -Average).Average), 2) } else { 0.0 }
    transparency_block_rate = if ($totalQueries -gt 0) { [Math]::Round(($overallTransparencyBlocked / [double]$totalQueries) * 100.0, 2) } else { 0.0 }
    retry_penalty_avg = $retryPenaltyAvg
    retry_penalty_p95 = $retryPenaltyP95
}
$overall | Add-Member -NotePropertyName rag_benefit_index -NotePropertyValue ([Math]::Round(($overall.avg_usefulness_score * 0.6) + ($overall.cache_hit_rate * 0.2) + ((100.0 - $overall.no_result_rate) * 0.2), 2)) -Force

$report = [PSCustomObject]@{
    generated_at = $referenceNow.ToString('s')
    from_date = $fromDate.ToString('yyyy-MM-dd')
    to_date = $today.ToString('yyyy-MM-dd')
    overall = $overall
    daily = $daily
    no_result_rate_by_query_type = $byQueryType
    by_workflow_phase = $byWorkflowPhase
    rag_benefit_delta_7d = [PSCustomObject]@{
        last_7d_avg = $last7Avg
        previous_7d_avg = $prev7Avg
        delta = $benefitDelta7d
    }
}

if ($EmitJson) {
    $report | ConvertTo-Json -Depth 6
}
else {
    Write-Output "RAG TELEMETRY REPORT ($($report.from_date) -> $($report.to_date))"
    Write-Output "overall: queries=$($overall.queries) usefulness=$($overall.avg_usefulness_score) cache_hit_rate=$($overall.cache_hit_rate)% no_result_rate=$($overall.no_result_rate)% transparency_block_rate=$($overall.transparency_block_rate)% success_proxy=$($overall.answer_success_proxy_rate)% ttf_actionable=$($overall.avg_time_to_first_actionable_seconds)s retry_penalty=$($overall.retry_penalty_avg) benefit_index=$($overall.rag_benefit_index)"
    foreach ($day in $daily) {
        Write-Output "- $($day.day): q=$($day.queries) usefulness=$($day.avg_usefulness_score) cache=$($day.cache_hit_rate)% no_result=$($day.no_result_rate)% transparency_block_rate=$($day.transparency_block_rate)% waste=$($day.avg_context_waste_ratio)% fresh=$($day.avg_freshness_hit_rate)% grounded=$($day.avg_decision_grounding_rate)% benefit=$($day.rag_benefit_index)"
    }
    foreach ($item in $report.no_result_rate_by_query_type) {
        Write-Output "- by_type: type=$($item.query_type) q=$($item.queries) no_result=$($item.no_result_rate)%"
    }
    foreach ($item in $report.by_workflow_phase) {
        Write-Output "- by_phase: phase=$($item.workflow_phase) q=$($item.queries) usefulness=$($item.avg_usefulness_score) latency_ms=$($item.avg_latency_ms) transparency_block_rate=$($item.transparency_block_rate)%"
    }
    Write-Output "benefit_delta_7d: last=$($report.rag_benefit_delta_7d.last_7d_avg) prev=$($report.rag_benefit_delta_7d.previous_7d_avg) delta=$($report.rag_benefit_delta_7d.delta)"
}
