param(
    [string]$ProjectRoot = '.',
    [string]$RagDir = '.mastermind',
    [switch]$FailOnStale,
    [switch]$FailOnPathLikeDomain,
    [switch]$EmitJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Normalize-RelativePath {
    param([string]$PathValue)

    if ([string]::IsNullOrWhiteSpace($PathValue)) {
        return ''
    }

    $normalized = $PathValue.Trim() -replace '\\', '/'
    $normalized = $normalized -replace '/+', '/'

    while ($normalized.StartsWith('./', [System.StringComparison]::Ordinal)) {
        $normalized = $normalized.Substring(2)
    }

    return $normalized
}

$resolvedRoot = (Resolve-Path $ProjectRoot).Path
$resolvedRag = if ([System.IO.Path]::IsPathRooted($RagDir)) { $RagDir } else { Join-Path $resolvedRoot $RagDir }
$nodesPath = Join-Path $resolvedRag 'nodes.jsonl'

$ignoredGeneratedArtifacts = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($artifactPath in @(
    '.github/agents/rag/nodes.jsonl',
    '.github/agents/rag/edges.jsonl',
    '.github/agents/rag/graph.json',
    '.github/agents/rag/token-index.json',
    '.github/agents/rag/full-build.marker',
    '.github/agents/rag/.write.lock'
)) {
    [void]$ignoredGeneratedArtifacts.Add((Normalize-RelativePath -PathValue $artifactPath))
}

if (-not (Test-Path $nodesPath)) {
    throw "Missing RAG file: $nodesPath"
}

$nodes = @(Get-Content -Path $nodesPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_ | ConvertFrom-Json })
$stale = New-Object System.Collections.Generic.List[object]
$pathLikeDomains = New-Object System.Collections.Generic.List[object]

foreach ($node in $nodes) {
    if (-not [string]::IsNullOrWhiteSpace([string]$node.domain) -and ([string]$node.domain -match '[/\\]')) {
        $pathLikeDomains.Add([PSCustomObject]@{ id = $node.id; domain = [string]$node.domain; type = [string]$node.type; path = [string]$node.path })
    }

    if ([string]::IsNullOrWhiteSpace($node.path)) { continue }

    $normalizedNodePath = Normalize-RelativePath -PathValue ([string]$node.path)
    if ($ignoredGeneratedArtifacts.Contains($normalizedNodePath)) {
        continue
    }

    if ($null -eq $node.metadata) { continue }

    $expected = ''
    if ($node.metadata.PSObject.Properties['hash']) {
        $expected = [string]$node.metadata.hash
    }
    elseif ($node.metadata.PSObject.Properties['source_hash']) {
        $expected = [string]$node.metadata.source_hash
    }

    if ([string]::IsNullOrWhiteSpace($expected)) { continue }

    $absolute = Join-Path $resolvedRoot $node.path
    if (-not (Test-Path $absolute)) {
        $stale.Add([PSCustomObject]@{ id = $node.id; path = $node.path; reason = 'missing-file' })
        continue
    }

    $actual = ''
    try {
        $actual = (Get-FileHash -Path $absolute -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    catch {
        $stale.Add([PSCustomObject]@{ id = $node.id; path = $node.path; reason = 'hash-error' })
        continue
    }

    if ($actual -ne $expected.ToLowerInvariant()) {
        $stale.Add([PSCustomObject]@{ id = $node.id; path = $node.path; reason = 'hash-mismatch' })
    }
}

$result = [PSCustomObject]@{
    stale_count = $stale.Count
    checked_nodes = @($nodes).Count
    path_like_domain_count = $pathLikeDomains.Count
    stale_nodes = @($stale.ToArray())
    path_like_domain_nodes = @($pathLikeDomains.ToArray())
    recommendation = if ($pathLikeDomains.Count -gt 0) { 'Run .github/agents/repair-rag-domain-data.ps1 and fix domain normalization sources.' } elseif ($stale.Count -gt 0) { 'Run .github/agents/build-rag-graph.ps1 to refresh RAG.' } else { 'RAG integrity OK.' }
}

if ($FailOnPathLikeDomain -and $pathLikeDomains.Count -gt 0) {
    throw "RAG path-like domains detected: $($pathLikeDomains.Count)"
}

if ($FailOnStale -and $stale.Count -gt 0) {
    throw "RAG stale entries detected: $($stale.Count)"
}

if ($EmitJson) {
    $result | ConvertTo-Json -Depth 6
}
else {
    Write-Output "RAG stale entries: $($stale.Count)"
    Write-Output "RAG path-like domains: $($pathLikeDomains.Count)"
    if ($pathLikeDomains.Count -gt 0) {
        Write-Output $result.recommendation
    }
    elseif ($stale.Count -gt 0) {
        Write-Output $result.recommendation
    }
}
