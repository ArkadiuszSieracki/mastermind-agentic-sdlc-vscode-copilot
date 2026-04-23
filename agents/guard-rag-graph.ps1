param(
    [string]$ProjectRoot = '.',
    [string]$RagDir = '.mastermind',
    [ValidateSet('incremental', 'full')]
    [string]$Mode = 'incremental',
    [string]$BaselinePath = '.github/agents/rag-quality-baseline.json',
    [switch]$UpdateBaseline
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$buildScript = Join-Path $scriptDir 'build-rag-graph.ps1'
$validateGraphScript = Join-Path $scriptDir 'validate-rag-graph.ps1'
$validateQualityScript = Join-Path $scriptDir 'validate-rag-quality.ps1'

foreach ($required in @($buildScript, $validateGraphScript, $validateQualityScript)) {
    if (-not (Test-Path $required)) {
        throw "Missing script: $required"
    }
}

$resolvedRoot = (Resolve-Path $ProjectRoot).Path
$resolvedRagDir = if ([System.IO.Path]::IsPathRooted($RagDir)) { $RagDir } else { Join-Path $resolvedRoot $RagDir }
$resolvedBaselinePath = if ([System.IO.Path]::IsPathRooted($BaselinePath)) { $BaselinePath } else { Join-Path $resolvedRoot $BaselinePath }

function Get-FileSummaryMetrics {
    param([string]$RagDirectory)

    $nodesPath = Join-Path $RagDirectory 'nodes.jsonl'
    if (-not (Test-Path $nodesPath)) {
        throw "Missing RAG nodes file: $nodesPath"
    }

    $nodes = @(Get-Content -Path $nodesPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_ | ConvertFrom-Json })
    $fileSummaries = @($nodes | Where-Object { $_.type -eq 'file_summary' -and -not [string]::IsNullOrWhiteSpace($_.text) })
    $lengths = @($fileSummaries | ForEach-Object { [int]$_.text.Length })

    $avg = if ($lengths.Count -gt 0) { [int](($lengths | Measure-Object -Average).Average) } else { 0 }
    $under120 = @($lengths | Where-Object { $_ -lt 120 }).Count
    $pctUnder120 = if ($lengths.Count -gt 0) { [Math]::Round(($under120 / $lengths.Count) * 100, 1) } else { 0 }

    return [PSCustomObject]@{
        file_summary_count = $fileSummaries.Count
        file_summary_avg_chars = $avg
        file_summary_pct_under120 = $pctUnder120
    }
}

function Add-Failure {
    param(
        [System.Collections.Generic.List[string]]$Failures,
        [string]$Message
    )

    $Failures.Add($Message) | Out-Null
}

Write-Host ''
Write-Host '==> Build RAG graph'
if ($Mode -eq 'full') {
    & $buildScript -ProjectRoot $resolvedRoot -OutputDir $resolvedRagDir -AllowAutomaticFullRebuild -EmitJson | Out-Null
}
else {
    & $buildScript -ProjectRoot $resolvedRoot -OutputDir $resolvedRagDir -Incremental -AllowAutomaticFullRebuild -EmitJson | Out-Null
}

Write-Host ''
Write-Host '==> Validate structural integrity'
$graphValidation = & $validateGraphScript -ProjectRoot $resolvedRoot -RagDir $resolvedRagDir -FailOnStale -FailOnPathLikeDomain -EmitJson | ConvertFrom-Json

Write-Host ''
Write-Host '==> Validate quality metrics'
$qualityValidation = & $validateQualityScript -ProjectRoot $resolvedRoot -RagDir $resolvedRagDir -EmitJson | ConvertFrom-Json
$summaryMetrics = Get-FileSummaryMetrics -RagDirectory $resolvedRagDir

$current = [PSCustomObject]@{
    timestamp = (Get-Date).ToString('o')
    quality = [PSCustomObject]@{
        status = [string]$qualityValidation.status
        metrics = $qualityValidation.metrics
    }
    summary = $summaryMetrics
}

if ($UpdateBaseline) {
    $baselinePayload = [PSCustomObject]@{
        quality = [PSCustomObject]@{
            avg_chars = [int]$qualityValidation.metrics.avg_chars
            pct_under50 = [double]$qualityValidation.metrics.pct_under50
            max_fan_in = [int]$qualityValidation.metrics.max_fan_in
            feature_nodes = [int]$qualityValidation.metrics.feature_nodes
            cap_count = [int]$qualityValidation.metrics.cap_count
        }
        summary = [PSCustomObject]@{
            file_summary_avg_chars = [int]$summaryMetrics.file_summary_avg_chars
            file_summary_pct_under120 = [double]$summaryMetrics.file_summary_pct_under120
        }
        regression_tolerance = [PSCustomObject]@{
            avg_chars_drop = 10
            pct_under50_increase = 5
            max_fan_in_increase = 25
            file_summary_avg_drop = 20
            file_summary_pct_under120_increase = 10
        }
    }

    $baselineDir = Split-Path -Parent $resolvedBaselinePath
    if (-not (Test-Path $baselineDir)) {
        New-Item -Path $baselineDir -ItemType Directory -Force | Out-Null
    }

    $baselinePayload | ConvertTo-Json -Depth 6 | Set-Content -Path $resolvedBaselinePath -Encoding UTF8
    Write-Host "Baseline updated: $resolvedBaselinePath"
    return
}

if (-not (Test-Path $resolvedBaselinePath)) {
    throw "Missing baseline file: $resolvedBaselinePath. Run guard-rag-graph.ps1 with -UpdateBaseline once."
}

$baseline = Get-Content -Path $resolvedBaselinePath -Raw | ConvertFrom-Json
$failures = New-Object System.Collections.Generic.List[string]

if ([string]$qualityValidation.status -eq 'BLOCK') {
    Add-Failure -Failures $failures -Message 'RAG quality status is BLOCK.'
}

# Hard constraints that should never regress.
if ([int]$qualityValidation.metrics.dup_edges -gt 0) {
    Add-Failure -Failures $failures -Message ("Duplicate edges detected: " + [string]$qualityValidation.metrics.dup_edges)
}

if ([int]$graphValidation.path_like_domain_count -gt 0) {
    Add-Failure -Failures $failures -Message ("Path-like domains detected: " + [string]$graphValidation.path_like_domain_count)
}

if ([int]$graphValidation.stale_count -gt 0) {
    Add-Failure -Failures $failures -Message ("Stale nodes detected: " + [string]$graphValidation.stale_count)
}

$avgCharsDropLimit = [int]$baseline.regression_tolerance.avg_chars_drop
$pctUnder50IncreaseLimit = [double]$baseline.regression_tolerance.pct_under50_increase
$fanInIncreaseLimit = [int]$baseline.regression_tolerance.max_fan_in_increase
$summaryAvgDropLimit = [int]$baseline.regression_tolerance.file_summary_avg_drop
$summaryPctUnder120IncreaseLimit = [double]$baseline.regression_tolerance.file_summary_pct_under120_increase

if ([int]$qualityValidation.metrics.avg_chars -lt ([int]$baseline.quality.avg_chars - $avgCharsDropLimit)) {
    Add-Failure -Failures $failures -Message (
        "avg_chars regressed: current=" + [string]$qualityValidation.metrics.avg_chars +
        ", baseline=" + [string]$baseline.quality.avg_chars +
        ", allowed_drop=" + [string]$avgCharsDropLimit
    )
}

if ([double]$qualityValidation.metrics.pct_under50 -gt ([double]$baseline.quality.pct_under50 + $pctUnder50IncreaseLimit)) {
    Add-Failure -Failures $failures -Message (
        "pct_under50 regressed: current=" + [string]$qualityValidation.metrics.pct_under50 +
        ", baseline=" + [string]$baseline.quality.pct_under50 +
        ", allowed_increase=" + [string]$pctUnder50IncreaseLimit
    )
}

if ([int]$qualityValidation.metrics.max_fan_in -gt ([int]$baseline.quality.max_fan_in + $fanInIncreaseLimit)) {
    Add-Failure -Failures $failures -Message (
        "max_fan_in regressed: current=" + [string]$qualityValidation.metrics.max_fan_in +
        ", baseline=" + [string]$baseline.quality.max_fan_in +
        ", allowed_increase=" + [string]$fanInIncreaseLimit
    )
}

if ([int]$summaryMetrics.file_summary_avg_chars -lt ([int]$baseline.summary.file_summary_avg_chars - $summaryAvgDropLimit)) {
    Add-Failure -Failures $failures -Message (
        "file_summary_avg_chars regressed: current=" + [string]$summaryMetrics.file_summary_avg_chars +
        ", baseline=" + [string]$baseline.summary.file_summary_avg_chars +
        ", allowed_drop=" + [string]$summaryAvgDropLimit
    )
}

if ([double]$summaryMetrics.file_summary_pct_under120 -gt ([double]$baseline.summary.file_summary_pct_under120 + $summaryPctUnder120IncreaseLimit)) {
    Add-Failure -Failures $failures -Message (
        "file_summary_pct_under120 regressed: current=" + [string]$summaryMetrics.file_summary_pct_under120 +
        ", baseline=" + [string]$baseline.summary.file_summary_pct_under120 +
        ", allowed_increase=" + [string]$summaryPctUnder120IncreaseLimit
    )
}

Write-Host ''
Write-Host '==> Guard summary'
Write-Host ("RAG status: " + [string]$qualityValidation.status)
Write-Host ("avg_chars: " + [string]$qualityValidation.metrics.avg_chars)
Write-Host ("pct_under50: " + [string]$qualityValidation.metrics.pct_under50)
Write-Host ("max_fan_in: " + [string]$qualityValidation.metrics.max_fan_in)
Write-Host ("file_summary_avg_chars: " + [string]$summaryMetrics.file_summary_avg_chars)
Write-Host ("file_summary_pct_under120: " + [string]$summaryMetrics.file_summary_pct_under120)

if ($failures.Count -gt 0) {
    Write-Host ''
    Write-Host 'RAG guard FAILED:'
    foreach ($item in @($failures)) {
        Write-Host (" - " + $item)
    }
    throw 'RAG graph regression guard failed.'
}

Write-Host 'RAG guard PASS.'
