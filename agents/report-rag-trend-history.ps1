param(
    [string]$ProjectRoot = '.',
    [string]$HistoryPath = '',
    [int]$LastN = 30,
    [int]$CompareRowsBack = 7,
    [switch]$EmitJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'get-artifact-paths.ps1')
if (-not $HistoryPath) { $HistoryPath = (Get-ArtifactPaths -ProjectRoot (Resolve-Path (Join-Path $PSScriptRoot '../..'))).RagTrendHistory }

function ConvertTo-DoubleInvariant {
    param([object]$Value)

    if ($null -eq $Value) { return 0.0 }
    [double]$num = 0.0
    if ([double]::TryParse([string]$Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$num)) {
        return $num
    }
    return 0.0
}

function TryParse-DoubleInvariant {
    param(
        [object]$Value,
        [ref]$ParsedValue
    )

    [double]$num = 0.0
    $ok = [double]::TryParse([string]$Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$num)
    if ($ok) {
        $ParsedValue.Value = $num
        return $true
    }

    return $false
}

function TryParse-IntInvariant {
    param(
        [object]$Value,
        [ref]$ParsedValue
    )

    [int]$num = 0
    $ok = [int]::TryParse([string]$Value, [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$num)
    if ($ok) {
        $ParsedValue.Value = $num
        return $true
    }

    return $false
}

function Get-Delta {
    param(
        [double]$Current,
        [double]$Reference
    )

    return [Math]::Round(($Current - $Reference), 2)
}

$resolvedRoot = (Resolve-Path -Path $ProjectRoot).Path
$resolvedHistoryPath = if ([System.IO.Path]::IsPathRooted($HistoryPath)) {
    $HistoryPath
} else {
    Join-Path -Path $resolvedRoot -ChildPath $HistoryPath
}

if (-not (Test-Path -Path $resolvedHistoryPath)) {
    throw ('History file not found: ' + $resolvedHistoryPath)
}

$rows = @(Import-Csv -Path $resolvedHistoryPath)
if ($rows.Count -eq 0) {
    throw 'History file is empty.'
}

$requiredColumns = @(
    'timestamp',
    'window_days',
    'queries',
    'avg_usefulness',
    'answer_success_proxy_rate',
    'freshness_hit_rate',
    'decision_grounding_rate',
    'context_waste_ratio',
    'rag_benefit_index',
    'quality_status'
)

$validEntries = @()
$skippedRecordsCount = 0

foreach ($row in $rows) {
    $missingRequired = $false
    foreach ($column in $requiredColumns) {
        if (-not $row.PSObject.Properties[$column] -or [string]::IsNullOrWhiteSpace([string]$row.$column)) {
            $missingRequired = $true
            break
        }
    }

    if ($missingRequired) {
        $skippedRecordsCount++
        continue
    }

    [datetime]$parsedTimestamp = [datetime]::MinValue
    $timestampOk = [datetime]::TryParse([string]$row.timestamp, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeLocal, [ref]$parsedTimestamp)
    if (-not $timestampOk) {
        $skippedRecordsCount++
        continue
    }

    [int]$parsedWindowDays = 0
    [int]$parsedQueries = 0
    [double]$parsedAvgUsefulness = 0.0
    [double]$parsedAnswerSuccess = 0.0
    [double]$parsedFreshness = 0.0
    [double]$parsedGrounding = 0.0
    [double]$parsedWaste = 0.0
    [double]$parsedBenefit = 0.0

    $numericOk =
        (TryParse-IntInvariant -Value $row.window_days -ParsedValue ([ref]$parsedWindowDays)) -and
        (TryParse-IntInvariant -Value $row.queries -ParsedValue ([ref]$parsedQueries)) -and
        (TryParse-DoubleInvariant -Value $row.avg_usefulness -ParsedValue ([ref]$parsedAvgUsefulness)) -and
        (TryParse-DoubleInvariant -Value $row.answer_success_proxy_rate -ParsedValue ([ref]$parsedAnswerSuccess)) -and
        (TryParse-DoubleInvariant -Value $row.freshness_hit_rate -ParsedValue ([ref]$parsedFreshness)) -and
        (TryParse-DoubleInvariant -Value $row.decision_grounding_rate -ParsedValue ([ref]$parsedGrounding)) -and
        (TryParse-DoubleInvariant -Value $row.context_waste_ratio -ParsedValue ([ref]$parsedWaste)) -and
        (TryParse-DoubleInvariant -Value $row.rag_benefit_index -ParsedValue ([ref]$parsedBenefit))

    if (-not $numericOk) {
        $skippedRecordsCount++
        continue
    }

    $validEntries += [PSCustomObject]@{
        timestamp = [string]$row.timestamp
        window_days = $parsedWindowDays
        queries = $parsedQueries
        avg_usefulness = $parsedAvgUsefulness
        answer_success_proxy_rate = $parsedAnswerSuccess
        freshness_hit_rate = $parsedFreshness
        decision_grounding_rate = $parsedGrounding
        context_waste_ratio = $parsedWaste
        rag_benefit_index = $parsedBenefit
        quality_status = [string]$row.quality_status
        quality_blockers = if ($row.PSObject.Properties['quality_blockers']) { [string]$row.quality_blockers } else { '' }
        parsed_timestamp = $parsedTimestamp
    }
}

if ($validEntries.Count -eq 0) {
    throw 'No valid history rows after validation.'
}

$sortedEntries = @($validEntries | Sort-Object -Property parsed_timestamp)
$sorted = $sortedEntries

$latestIndex = $sorted.Count - 1
$latest = $sorted[$latestIndex]
$referenceIndex = $latestIndex - [Math]::Max($CompareRowsBack, 1)
if ($referenceIndex -lt 0) { $referenceIndex = 0 }
$reference = $sorted[$referenceIndex]

$delta = [PSCustomObject]@{
    avg_usefulness = Get-Delta -Current (ConvertTo-DoubleInvariant $latest.avg_usefulness) -Reference (ConvertTo-DoubleInvariant $reference.avg_usefulness)
    answer_success_proxy_rate = Get-Delta -Current (ConvertTo-DoubleInvariant $latest.answer_success_proxy_rate) -Reference (ConvertTo-DoubleInvariant $reference.answer_success_proxy_rate)
    freshness_hit_rate = Get-Delta -Current (ConvertTo-DoubleInvariant $latest.freshness_hit_rate) -Reference (ConvertTo-DoubleInvariant $reference.freshness_hit_rate)
    decision_grounding_rate = Get-Delta -Current (ConvertTo-DoubleInvariant $latest.decision_grounding_rate) -Reference (ConvertTo-DoubleInvariant $reference.decision_grounding_rate)
    context_waste_ratio = Get-Delta -Current (ConvertTo-DoubleInvariant $latest.context_waste_ratio) -Reference (ConvertTo-DoubleInvariant $reference.context_waste_ratio)
    rag_benefit_index = Get-Delta -Current (ConvertTo-DoubleInvariant $latest.rag_benefit_index) -Reference (ConvertTo-DoubleInvariant $reference.rag_benefit_index)
}

$seriesCount = [Math]::Min([Math]::Max($LastN, 1), $sorted.Count)
$startIndex = $sorted.Count - $seriesCount
$validatedSeriesRows = @($sorted[$startIndex..($sorted.Count - 1)])
$series = @($validatedSeriesRows | ForEach-Object {
        [PSCustomObject]@{
            timestamp = [string]$_.timestamp
            window_days = $_.window_days
            queries = $_.queries
            avg_usefulness = [Math]::Round($_.avg_usefulness, 2)
            answer_success_proxy_rate = [Math]::Round($_.answer_success_proxy_rate, 2)
            freshness_hit_rate = [Math]::Round($_.freshness_hit_rate, 2)
            decision_grounding_rate = [Math]::Round($_.decision_grounding_rate, 2)
            context_waste_ratio = [Math]::Round($_.context_waste_ratio, 2)
            rag_benefit_index = [Math]::Round($_.rag_benefit_index, 2)
            quality_status = [string]$_.quality_status
            quality_blockers = [string]$_.quality_blockers
        }
    })

$result = [PSCustomObject]@{
    latest_snapshot = $latest
    reference_snapshot = [PSCustomObject]$reference
    compare_rows_back = [Math]::Max($CompareRowsBack, 1)
    delta = $delta
    series = $series
}

if ($skippedRecordsCount -gt 0) {
    Write-Warning ('Skipped invalid history rows: ' + [string]$skippedRecordsCount)
}

if ($EmitJson) {
    $result | ConvertTo-Json -Depth 7
    exit 0
}

Write-Output ('RAG trend latest=' + [string]$latest.timestamp + ' reference=' + [string]$reference.timestamp + ' compare_rows_back=' + [string]([Math]::Max($CompareRowsBack, 1)))
Write-Output (
    'latest: usefulness=' + [string]$latest.avg_usefulness +
    ' success_proxy=' + [string]$latest.answer_success_proxy_rate +
    ' freshness=' + [string]$latest.freshness_hit_rate +
    ' grounding=' + [string]$latest.decision_grounding_rate +
    ' waste=' + [string]$latest.context_waste_ratio +
    ' benefit=' + [string]$latest.rag_benefit_index +
    ' quality=' + [string]$latest.quality_status
)
Write-Output (
    'delta: usefulness=' + [string]$delta.avg_usefulness +
    ' success_proxy=' + [string]$delta.answer_success_proxy_rate +
    ' freshness=' + [string]$delta.freshness_hit_rate +
    ' grounding=' + [string]$delta.decision_grounding_rate +
    ' waste=' + [string]$delta.context_waste_ratio +
    ' benefit=' + [string]$delta.rag_benefit_index
)
Write-Output ('series_count=' + [string]$series.Count)
