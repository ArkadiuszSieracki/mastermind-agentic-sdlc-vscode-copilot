param(
    [string]$ProjectRoot = '.',
    [string]$HistoryPath = '',
    [int]$Days = 7,
    [ValidateSet('quick', 'full', 'incremental', 'refresh-index', 'refresh-summaries', 'refresh-index-and-summaries')]
    [string]$MaintenanceMode = 'quick',
    [switch]$SkipMaintenance,
    [switch]$EmitJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'get-artifact-paths.ps1')
if (-not $HistoryPath) { $HistoryPath = '.mastermind/rag-trend-history.csv' }
if (-not [System.IO.Path]::IsPathRooted($HistoryPath)) { $HistoryPath = Join-Path $ProjectRoot $HistoryPath }

function ConvertTo-DoubleInvariant {
    param([object]$Value)

    if ($null -eq $Value) { return 0.0 }
    [double]$num = 0.0
    if ([double]::TryParse([string]$Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$num)) {
        return $num
    }
    return 0.0
}

function Ensure-ParentDirectory {
    param([string]$FilePath)

    $parent = Split-Path -Parent $FilePath
    if (-not [string]::IsNullOrWhiteSpace($parent) -and -not (Test-Path -Path $parent)) {
        [void](New-Item -Path $parent -ItemType Directory -Force)
    }
}

function Format-QualityBlockers {
    param([object]$Severities)

    if ($null -eq $Severities) { return '' }

    $pairs = New-Object System.Collections.Generic.List[string]
    foreach ($property in @($Severities.PSObject.Properties)) {
        $severity = [string]$property.Value
        if ($severity -eq 'BLOCK' -or $severity -eq 'WARN') {
            $pairs.Add(($property.Name + ':' + $severity))
        }
    }

    if ($pairs.Count -eq 0) { return '' }
    return ($pairs -join '|')
}

$resolvedRoot = (Resolve-Path -Path $ProjectRoot).Path
$resolvedHistoryPath = if ([System.IO.Path]::IsPathRooted($HistoryPath)) {
    $HistoryPath
} else {
    Join-Path -Path $resolvedRoot -ChildPath $HistoryPath
}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$maintenanceScript = Join-Path -Path $scriptDir -ChildPath 'run-rag-maintenance.ps1'
$telemetryScript = Join-Path -Path $scriptDir -ChildPath 'report-rag-query-telemetry.ps1'
$usefulnessScript = Join-Path -Path $scriptDir -ChildPath 'report-rag-usefulness.ps1'
$qualityScript = Join-Path -Path $scriptDir -ChildPath 'validate-rag-quality.ps1'

foreach ($required in @($maintenanceScript, $telemetryScript, $usefulnessScript, $qualityScript)) {
    if (-not (Test-Path -Path $required)) {
        throw ('Missing required script: ' + $required)
    }
}

if (-not $SkipMaintenance) {
    & $maintenanceScript -ProjectRoot $resolvedRoot -Mode $MaintenanceMode -SkipUsefulnessReport
}

$telemetryJson = & $telemetryScript -ProjectRoot $resolvedRoot -Days $Days -EmitJson
$usefulnessJson = & $usefulnessScript -EmitJson
$qualityJson = & $qualityScript -ProjectRoot $resolvedRoot -EmitJson

if ([string]::IsNullOrWhiteSpace([string]$telemetryJson)) { throw 'Telemetry script returned empty JSON.' }
if ([string]::IsNullOrWhiteSpace([string]$usefulnessJson)) { throw 'Usefulness script returned empty JSON.' }
if ([string]::IsNullOrWhiteSpace([string]$qualityJson)) { throw 'Quality script returned empty JSON.' }

$telemetry = $telemetryJson | ConvertFrom-Json
$usefulness = $usefulnessJson | ConvertFrom-Json
$quality = $qualityJson | ConvertFrom-Json

$overallTelemetry = $telemetry.overall
$overallUsefulness = $usefulness.overall
if ($null -eq $overallTelemetry) { throw 'Telemetry JSON has no overall section.' }
if ($null -eq $overallUsefulness) { throw 'Usefulness JSON has no overall section.' }
if ($null -eq $quality.status) { throw 'Quality JSON has no status.' }

$timestamp = (Get-Date).ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
$qualityBlockers = Format-QualityBlockers -Severities $quality.severities

$snapshot = [PSCustomObject]@{
    timestamp = $timestamp
    window_days = $Days
    queries = [int]$overallTelemetry.queries
    avg_usefulness = [Math]::Round((ConvertTo-DoubleInvariant $overallTelemetry.avg_usefulness_score), 2)
    cache_hit_rate = [Math]::Round((ConvertTo-DoubleInvariant $overallTelemetry.cache_hit_rate), 2)
    no_result_rate = [Math]::Round((ConvertTo-DoubleInvariant $overallTelemetry.no_result_rate), 2)
    answer_success_proxy_rate = [Math]::Round((ConvertTo-DoubleInvariant $overallTelemetry.answer_success_proxy_rate), 2)
    freshness_hit_rate = [Math]::Round((ConvertTo-DoubleInvariant $overallTelemetry.freshness_hit_rate), 2)
    decision_grounding_rate = [Math]::Round((ConvertTo-DoubleInvariant $overallTelemetry.decision_grounding_rate), 2)
    context_waste_ratio = [Math]::Round((ConvertTo-DoubleInvariant $overallTelemetry.avg_context_waste_ratio), 2)
    retry_penalty_avg = [Math]::Round((ConvertTo-DoubleInvariant $overallTelemetry.retry_penalty_avg), 2)
    rag_benefit_index = [Math]::Round((ConvertTo-DoubleInvariant $overallTelemetry.rag_benefit_index), 2)
    quality_status = [string]$quality.status
    quality_blockers = $qualityBlockers
}

Ensure-ParentDirectory -FilePath $resolvedHistoryPath

$headers = @(
    'timestamp',
    'window_days',
    'queries',
    'avg_usefulness',
    'cache_hit_rate',
    'no_result_rate',
    'answer_success_proxy_rate',
    'freshness_hit_rate',
    'decision_grounding_rate',
    'context_waste_ratio',
    'retry_penalty_avg',
    'rag_benefit_index',
    'quality_status',
    'quality_blockers'
)

if (-not (Test-Path -Path $resolvedHistoryPath)) {
    ($headers -join ',') | Set-Content -Path $resolvedHistoryPath -Encoding ascii
}

$csvLine = @(
    $snapshot.timestamp,
    [string]$snapshot.window_days,
    [string]$snapshot.queries,
    [string]$snapshot.avg_usefulness,
    [string]$snapshot.cache_hit_rate,
    [string]$snapshot.no_result_rate,
    [string]$snapshot.answer_success_proxy_rate,
    [string]$snapshot.freshness_hit_rate,
    [string]$snapshot.decision_grounding_rate,
    [string]$snapshot.context_waste_ratio,
    [string]$snapshot.retry_penalty_avg,
    [string]$snapshot.rag_benefit_index,
    $snapshot.quality_status,
    $snapshot.quality_blockers
) -join ','

Add-Content -Path $resolvedHistoryPath -Value $csvLine -Encoding ascii

Write-Output (
    'RAG snapshot saved: ' +
    'queries=' + [string]$snapshot.queries +
    ' usefulness=' + [string]$snapshot.avg_usefulness +
    ' benefit=' + [string]$snapshot.rag_benefit_index +
    ' quality=' + $snapshot.quality_status +
    ' blockers=' + $(if ([string]::IsNullOrWhiteSpace($snapshot.quality_blockers)) { 'none' } else { $snapshot.quality_blockers })
)

if ($EmitJson) {
    $snapshot | ConvertTo-Json -Depth 5
}
