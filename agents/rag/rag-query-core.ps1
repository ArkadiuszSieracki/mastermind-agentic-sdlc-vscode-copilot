Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-NodeHash {
    param([object]$Node)

    if ($null -eq $Node.metadata) { return '' }
    if ($Node.metadata.PSObject.Properties['hash']) { return [string]$Node.metadata.hash }
    if ($Node.metadata.PSObject.Properties['source_hash']) { return [string]$Node.metadata.source_hash }
    return ''
}

function Get-NodeFreshness {
    param(
        [string]$Root,
        [object]$Node
    )

    if ([string]::IsNullOrWhiteSpace($Node.path)) { return 'unknown' }

    $expected = Get-NodeHash -Node $Node
    if ([string]::IsNullOrWhiteSpace($expected)) { return 'unknown' }

    $absolute = Join-Path $Root $Node.path
    if (-not (Test-Path $absolute)) { return 'missing' }

    try {
        $actual = (Get-FileHash -Path $absolute -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    catch {
        return 'unknown'
    }

    if ($actual -eq $expected.ToLowerInvariant()) { return 'fresh' }
    return 'stale'
}

function Get-TypeBoost {
    param([string]$NodeType)

    switch ($NodeType) {
        'business_capability' { return 8 }
        'decision' { return 7 }
        'feature_summary' { return 6 }
        'file_summary' { return 6 }
        'feature' { return 5 }
        'code_file' { return 4 }
        default { return 2 }
    }
}

function Build-EdgeDegreeMap {
    param([object[]]$Edges)

    $edgeDegree = @{}
    foreach ($edge in $Edges) {
        $from = [string]$edge.from
        $to = [string]$edge.to
        if (-not $edgeDegree.ContainsKey($from)) { $edgeDegree[$from] = 0 }
        if (-not $edgeDegree.ContainsKey($to)) { $edgeDegree[$to] = 0 }
        $edgeDegree[$from] += 1
        $edgeDegree[$to] += 1
    }

    return $edgeDegree
}

function New-ScoredResult {
    param(
        [string]$ResolvedRoot,
        [object]$Node,
        [int]$TokenHits,
        [int]$Degree,
        [bool]$ExcludeStale
    )

    $freshness = Get-NodeFreshness -Root $ResolvedRoot -Node $Node
    if ($ExcludeStale -and $freshness -eq 'stale') {
        return $null
    }

    $score = ($TokenHits * 10) + (Get-TypeBoost -NodeType $Node.type) + ([Math]::Min($Degree, 6))
    if ($freshness -eq 'fresh') { $score += 4 }
    if ($freshness -eq 'stale') { $score -= 30 }

    return [PSCustomObject]@{
        score = $score
        freshness = $freshness
        token_hits = $TokenHits
        degree = $Degree
        node = $Node
    }
}