param(
    [string]$ProjectRoot = '.',
    [string]$RagDir = '.mastermind',
    [switch]$FailOnBlock,
    [switch]$EmitJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$resolvedRoot = (Resolve-Path $ProjectRoot).Path
$resolvedRag  = if ([System.IO.Path]::IsPathRooted($RagDir)) { $RagDir } else { Join-Path $resolvedRoot $RagDir }

$nodesPath = Join-Path $resolvedRag 'nodes.jsonl'
$edgesPath = Join-Path $resolvedRag 'edges.jsonl'

if (-not (Test-Path $nodesPath)) { throw "Missing: $nodesPath" }
if (-not (Test-Path $edgesPath)) { throw "Missing: $edgesPath" }

$nodes = @(Get-Content $nodesPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_ | ConvertFrom-Json })
$edges = @(Get-Content $edgesPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_ | ConvertFrom-Json })

# --- Chunk quality ---
$textNodes  = @($nodes | Where-Object { -not [string]::IsNullOrWhiteSpace($_.text) })
$lengths    = $textNodes | ForEach-Object { [int]$_.text.Length }
$avgChars   = if ($lengths.Count -gt 0) { [int](($lengths | Measure-Object -Average).Average) } else { 0 }
$under50    = ($lengths | Where-Object { $_ -lt 50  }).Count
$under150   = ($lengths | Where-Object { $_ -lt 150 }).Count
$maxChars   = if ($lengths.Count -gt 0) { ($lengths | Measure-Object -Maximum).Maximum } else { 0 }
$pctUnder50 = if ($textNodes.Count -gt 0) { [Math]::Round($under50  / $textNodes.Count * 100, 1) } else { 0 }

# --- Feature coverage ---
$featureNodes = @($nodes | Where-Object { $_.type -in @('feature', 'feature_summary') })
$featureCount = $featureNodes.Count

# --- Capability fan-in ---
$capEdges    = @($edges | Where-Object { $_.relation -eq 'supports_capability' })
$capFanIn    = @($capEdges | Group-Object to | Sort-Object Count -Descending)
$maxFanIn    = if ($capFanIn.Count -gt 0) { $capFanIn[0].Count } else { 0 }
$capNodes    = @($nodes | Where-Object { $_.type -eq 'business_capability' })
$capCount    = $capNodes.Count

# --- Duplicate edges ---
$dupEdges    = @($edges | Group-Object { "$($_.from)||$($_.relation)||$($_.to)" } | Where-Object { $_.Count -gt 1 })
$dupCount    = $dupEdges.Count

# --- External deps without domain ---
$extNoDomain    = @($nodes | Where-Object { $_.type -eq 'external_dependency' -and [string]::IsNullOrWhiteSpace($_.domain) })
$extAllCount    = @($nodes | Where-Object { $_.type -eq 'external_dependency' }).Count
$extNoDomainPct = if ($extAllCount -gt 0) {
    [Math]::Round($extNoDomain.Count / $extAllCount * 100, 1)
} else { 0 }

# --- Severity thresholds ---
function Get-Severity {
    param([string]$Metric, $Value)
    switch ($Metric) {
        'avg_chars'       { if ($Value -lt 80)  { 'BLOCK' } elseif ($Value -lt 150) { 'WARN' } else { 'OK' } }
        'pct_under50'     { if ($Value -gt 60)  { 'BLOCK' } elseif ($Value -gt 35)  { 'WARN' } else { 'OK' } }
        'feature_nodes'   { if ($Value -lt 5)   { 'BLOCK' } elseif ($Value -lt 50)  { 'WARN' } else { 'OK' } }
        'cap_count'       { if ($Value -lt 10)  { 'BLOCK' } elseif ($Value -lt 20)  { 'WARN' } else { 'OK' } }
        'max_fan_in'      { if ($Value -gt 200) { 'BLOCK' } elseif ($Value -gt 100) { 'WARN' } else { 'OK' } }
        'dup_edges'       { if ($Value -gt 50)  { 'BLOCK' } elseif ($Value -gt 0)   { 'WARN' } else { 'OK' } }
        default           { 'OK' }
    }
}

$metrics = [ordered]@{
    total_nodes      = $nodes.Count
    total_edges      = $edges.Count
    avg_chars        = $avgChars
    max_chars        = $maxChars
    pct_under50      = $pctUnder50
    feature_nodes    = $featureCount
    cap_count        = $capCount
    max_fan_in       = $maxFanIn
    dup_edges        = $dupCount
    ext_no_domain_pct = $extNoDomainPct
}

$severities = [ordered]@{}
foreach ($key in $metrics.Keys) {
    $severities[$key] = Get-Severity -Metric $key -Value $metrics[$key]
}

$overallStatus = if ($severities.Values -contains 'BLOCK') { 'BLOCK' } `
    elseif ($severities.Values -contains 'WARN')  { 'WARN'  } `
    else { 'OK' }

$result = [PSCustomObject]@{
    status     = $overallStatus
    metrics    = [PSCustomObject]$metrics
    severities = [PSCustomObject]$severities
    top_fan_in_capabilities = @($capFanIn | Select-Object -First 5 | ForEach-Object {
        [PSCustomObject]@{ capability = $_.Name; in_edges = $_.Count }
    })
    recommendation = switch ($overallStatus) {
        'BLOCK' { 'Retrieval aktywnie zdegradowany. Napraw BLOCKery przed merge.' }
        'WARN'  { 'Retrieval dziala, ale jakosc ponizej optimum. Zaplanuj poprawki.' }
        'OK'    { 'RAG quality OK.' }
    }
}

if ($FailOnBlock -and $overallStatus -eq 'BLOCK') {
    throw "RAG quality BLOCK: $($severities.GetEnumerator() | Where-Object { $_.Value -eq 'BLOCK' } | ForEach-Object { $_.Key } | Join-String -Separator ', ')"
}

if ($EmitJson) {
    $result | ConvertTo-Json -Depth 5
} else {
    Write-Output "RAG Quality: $overallStatus | nodes=$($nodes.Count) edges=$($edges.Count)"
    Write-Output "  chunks:   avg=$avgChars chars | <50chars=$pctUnder50% | max=$maxChars"
    Write-Output "  features: $featureCount nodes"
    Write-Output "  caps:     $capCount nodes | max_fan_in=$maxFanIn"
    Write-Output "  dups:     $dupCount"
    Write-Output "  ext_no_domain: $extNoDomainPct%"
    if ($overallStatus -ne 'OK') {
        Write-Output ""
        Write-Output $result.recommendation
        $severities.GetEnumerator() | Where-Object { $_.Value -ne 'OK' } | ForEach-Object {
            Write-Output "  [$($_.Value)] $($_.Key) = $($metrics[$_.Key])"
        }
    }
}
