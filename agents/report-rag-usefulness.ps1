param(
    [string[]]$QueryFiles = @(),
    [switch]$EmitJson,
    [int]$BottomN = 5
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'get-artifact-paths.ps1')
if (-not $QueryFiles -or $QueryFiles.Count -eq 0) {
    $artifactPaths = Get-ArtifactPaths -ProjectRoot (Resolve-Path (Join-Path $PSScriptRoot '../..'))
    $queryTelemetryPath = ''
    if ($null -ne $artifactPaths) {
        if ($artifactPaths.ContainsKey('query_telemetry')) {
            $queryTelemetryPath = [string]$artifactPaths['query_telemetry']
        }
        elseif ($artifactPaths.ContainsKey('QueryTelemetry')) {
            $queryTelemetryPath = [string]$artifactPaths['QueryTelemetry']
        }
    }

    $QueryFiles = @(
        $queryTelemetryPath,
        '.mastermind/legacy/query-telemetry.csv.legacy-20260410081732',
        '.mastermind/legacy/query-telemetry.csv.legacy-20260410112156'
    )
}

function To-DoubleOrNull {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    $v = $Value.Trim().Replace('%', '')
    [double]$num = 0
    if ([double]::TryParse($v, [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$num)) {
        return $num
    }
    return $null
}

function To-IntOrNull {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    [int]$num = 0
    if ([int]::TryParse($Value.Trim(), [ref]$num)) {
        return $num
    }
    return $null
}

function Avg {
    param([object[]]$Values)

    $vals = @($Values | Where-Object { $null -ne $_ })
    if ($vals.Count -eq 0) { return $null }
    return ($vals | Measure-Object -Average).Average
}

function Ratio {
    param([int]$Num, [int]$Den)

    if ($Den -le 0) { return 0 }
    return [math]::Round((100.0 * $Num / $Den), 2)
}

$allRows = New-Object System.Collections.ArrayList
$loadedFiles = New-Object System.Collections.ArrayList

foreach ($file in $QueryFiles) {
    if (-not (Test-Path $file)) { continue }

    $rows = @(Import-Csv -Path $file)
    if ($rows.Count -eq 0) { continue }

    [void]$loadedFiles.Add($file)

    foreach ($row in $rows) {
        $phase = if ($row.PSObject.Properties.Name -contains 'workflow_phase' -and -not [string]::IsNullOrWhiteSpace($row.workflow_phase)) {
            $row.workflow_phase
        }
        else {
            'unknown'
        }

        [void]$allRows.Add([PSCustomObject]@{
                date = $row.date
                query_hash = $row.query_hash
                answer_mode = $row.answer_mode
                workflow_phase = $phase
                query_type = $row.query_type
                cache_hit = (To-IntOrNull $row.cache_hit)
                result_count = (To-IntOrNull $row.result_count)
                actionable_hit = (To-IntOrNull $row.actionable_hit)
                freshness_hit_rate = (To-DoubleOrNull $row.freshness_hit_rate)
                decision_grounding_rate = (To-DoubleOrNull $row.decision_grounding_rate)
                context_waste_ratio = (To-DoubleOrNull $row.context_waste_ratio)
                latency_ms = (To-IntOrNull $row.latency_ms)
                usefulness_score = (To-DoubleOrNull $row.usefulness_score)
            })
    }
}

if ($allRows.Count -eq 0) {
    Write-Host 'Brak danych telemetry query. Sprawdz sciezki plikow.'
    exit 1
}

$rows = @($allRows.ToArray())
$usefulnessValues = @($rows | Where-Object { $null -ne $_.usefulness_score } | Sort-Object usefulness_score | ForEach-Object { $_.usefulness_score })
$medianUsefulness = $null
if ($usefulnessValues.Count -gt 0) {
    $medianUsefulness = [math]::Round($usefulnessValues[[int][math]::Floor(($usefulnessValues.Count - 1) / 2)], 2)
}

$overall = [PSCustomObject]@{
    total_queries = $rows.Count
    avg_usefulness = [math]::Round((Avg ($rows | ForEach-Object { $_.usefulness_score })), 2)
    median_usefulness = $medianUsefulness
    avg_latency_ms = [math]::Round((Avg ($rows | ForEach-Object { $_.latency_ms })), 0)
    cache_hit_rate = (Ratio -Num (@($rows | Where-Object { $_.cache_hit -eq 1 }).Count) -Den $rows.Count)
    actionable_hit_rate = (Ratio -Num (@($rows | Where-Object { $_.actionable_hit -eq 1 }).Count) -Den $rows.Count)
    avg_freshness_hit_rate = [math]::Round((Avg ($rows | ForEach-Object { $_.freshness_hit_rate })), 2)
    avg_decision_grounding_rate = [math]::Round((Avg ($rows | ForEach-Object { $_.decision_grounding_rate })), 2)
    avg_context_waste_ratio = [math]::Round((Avg ($rows | ForEach-Object { $_.context_waste_ratio })), 2)
}

$byMode = @(
    $rows | Group-Object answer_mode | ForEach-Object {
        $groupRows = @($_.Group)
        [PSCustomObject]@{
            answer_mode = $_.Name
            queries = $groupRows.Count
            avg_usefulness = [math]::Round((Avg ($groupRows | ForEach-Object { $_.usefulness_score })), 2)
            avg_latency_ms = [math]::Round((Avg ($groupRows | ForEach-Object { $_.latency_ms })), 0)
            avg_context_waste_ratio = [math]::Round((Avg ($groupRows | ForEach-Object { $_.context_waste_ratio })), 2)
            actionable_hit_rate = (Ratio -Num (@($groupRows | Where-Object { $_.actionable_hit -eq 1 }).Count) -Den $groupRows.Count)
        }
    } | Sort-Object avg_usefulness -Descending
)

$byPhase = @(
    $rows | Group-Object workflow_phase | ForEach-Object {
        $groupRows = @($_.Group)
        [PSCustomObject]@{
            workflow_phase = $_.Name
            queries = $groupRows.Count
            avg_usefulness = [math]::Round((Avg ($groupRows | ForEach-Object { $_.usefulness_score })), 2)
            avg_latency_ms = [math]::Round((Avg ($groupRows | ForEach-Object { $_.latency_ms })), 0)
            avg_freshness_hit_rate = [math]::Round((Avg ($groupRows | ForEach-Object { $_.freshness_hit_rate })), 2)
            avg_decision_grounding_rate = [math]::Round((Avg ($groupRows | ForEach-Object { $_.decision_grounding_rate })), 2)
        }
    } | Sort-Object avg_usefulness -Descending
)

$bottomQueries = @(
    $rows | Where-Object { $null -ne $_.usefulness_score } | Sort-Object usefulness_score, latency_ms | Select-Object -First $BottomN
)

$retrieval = $byMode | Where-Object { $_.answer_mode -eq 'retrieval' }
$deterministic = $byMode | Where-Object { $_.answer_mode -eq 'deterministic' }

$recommendations = New-Object System.Collections.Generic.List[string]

if ($retrieval -and $deterministic -and $retrieval.avg_usefulness -lt ($deterministic.avg_usefulness - 15)) {
    $recommendations.Add('Retrieval ma duzo nizsza użytecznosc niz deterministic: wlacz routing warunkowy (retrieval tylko dla query typu decision/feature/dependency).')
}
if ($overall.avg_freshness_hit_rate -lt 25) {
    $recommendations.Add('Niski freshness hit rate: odswiezaj RAG czesciej i wymusz walidacje stale_nodes przed query krytycznym.')
}
if ($overall.avg_decision_grounding_rate -lt 30) {
    $recommendations.Add('Niski decision grounding: podnies priorytet node typu decision i dodaj minimum 1 decyzje do top-k dla zapytan status/review.')
}
if ($overall.avg_context_waste_ratio -gt 80) {
    $recommendations.Add('Wysoki context waste: obniz limit top-k i preferuj workflow_stats/ownership/trend dla pytan statusowych.')
}

$recommendations.Add('Nie przenos calej komunikacji agentow do samego RAG/skills. Najlepszy model to HYBRYDA: kontraktowe dane z RAG + krotki tekst decyzyjny.')
$recommendations.Add('Wprowadz envelope odpowiedzi agenta: intents + referenced_node_ids + blockers + next_step. To zmniejszy halucynacje i straty kontekstu.')

$report = [PSCustomObject]@{
    generated_at = (Get-Date).ToString('o')
    files_loaded = @($loadedFiles)
    overall = $overall
    by_mode = $byMode
    by_workflow_phase = $byPhase
    bottom_queries = $bottomQueries
    recommendations = @($recommendations)
}

if ($EmitJson) {
    $report | ConvertTo-Json -Depth 8
    exit 0
}

Write-Host '=== RAG USEFULNESS REPORT ==='
Write-Host ('Files loaded: ' + ($loadedFiles -join ', '))
Write-Host ('Total queries: ' + $overall.total_queries)
Write-Host ('Avg usefulness: ' + $overall.avg_usefulness)
Write-Host ('Median usefulness: ' + $overall.median_usefulness)
Write-Host ('Avg latency (ms): ' + $overall.avg_latency_ms)
Write-Host ('Cache hit rate (%): ' + $overall.cache_hit_rate)
Write-Host ('Actionable hit rate (%): ' + $overall.actionable_hit_rate)
Write-Host ('Avg freshness hit rate: ' + $overall.avg_freshness_hit_rate)
Write-Host ('Avg decision grounding rate: ' + $overall.avg_decision_grounding_rate)
Write-Host ('Avg context waste ratio: ' + $overall.avg_context_waste_ratio)
Write-Host ''

Write-Host '--- By Mode ---'
$byMode | Format-Table -AutoSize | Out-String | Write-Host
Write-Host '--- By Workflow Phase ---'
$byPhase | Format-Table -AutoSize | Out-String | Write-Host
Write-Host '--- Bottom Queries ---'
$bottomQueries | Select-Object date, answer_mode, workflow_phase, query_type, usefulness_score, latency_ms, context_waste_ratio | Format-Table -AutoSize | Out-String | Write-Host
Write-Host '--- Recommendations ---'
$recommendations | ForEach-Object { Write-Host ('- ' + $_) }
