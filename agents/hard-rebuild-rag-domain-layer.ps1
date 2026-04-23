param(
    [string]$ProjectRoot = '.',
    [string]$RagDir = '.mastermind',
    [object[]]$DomainRules = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-DomainFromPathSafe {
    param([string]$Path, [object[]]$DomainRules = @())
    $normalized = $Path.Replace('\', '/').ToLower().TrimStart('.').TrimStart('/')
    $parts = $normalized -split '/'
    if ($parts.Count -eq 0) { return 'unknown' }

    foreach ($rule in $DomainRules) {
        $root = $rule.root.ToLower()
        if ($parts[0] -ne $root) { continue }
        # exact domain override
        if ($rule.PSObject.Properties['domain']) { return $rule.domain }
        # subroot check
        if ($rule.PSObject.Properties['subroot'] -and $parts.Count -gt 2) {
            if ($parts[1] -eq $rule.subroot.ToLower()) {
                $idx = [int]$rule.domainIndex
                if ($parts.Count -gt $idx) { return $parts[$idx] }
                return $rule.fallback
            }
            return $rule.fallback
        }
        # simple index
        if ($rule.PSObject.Properties['domainIndex']) {
            $idx = [int]$rule.domainIndex
            if ($parts.Count -gt $idx) { return $parts[$idx] }
        }
        return $rule.PSObject.Properties['fallback'] ? $rule.fallback : $parts[0]
    }
    # generic fallback
    return $parts[0]
}

function Is-PathLikeDomain {
    param([string]$Domain)

    if ([string]::IsNullOrWhiteSpace($Domain)) { return $false }
    return ($Domain -match '[\\/]')
}

$resolvedRoot = (Resolve-Path $ProjectRoot).Path
$resolvedRagDir = if ([System.IO.Path]::IsPathRooted($RagDir)) { $RagDir } else { Join-Path $resolvedRoot $RagDir }

$nodesPath = Join-Path $resolvedRagDir 'nodes.jsonl'
$edgesPath = Join-Path $resolvedRagDir 'edges.jsonl'
$graphPath = Join-Path $resolvedRagDir 'graph.json'
$tokenIndexPath = Join-Path $resolvedRagDir 'token-index.json'

if (-not (Test-Path $nodesPath) -or -not (Test-Path $edgesPath)) {
    throw "Missing RAG files: $nodesPath or $edgesPath"
}

$nodes = @(Get-Content -Path $nodesPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_ | ConvertFrom-Json })
$edges = @()
if (Test-Path $edgesPath) {
    $edges = @(Get-Content -Path $edgesPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_ | ConvertFrom-Json })
}

$beforeDomains = @($nodes | Where-Object { [string]$_.type -eq 'domain' }).Count
$beforePathLikeDomains = @($nodes | Where-Object {
        [string]$_.type -eq 'domain' -and (Is-PathLikeDomain -Domain ([string]$_.title))
    }).Count

# 1) Normalize node.domain for file-backed nodes and sanitize legacy path-like values.
foreach ($node in $nodes) {
    if (-not $node.PSObject.Properties['domain']) {
        $node | Add-Member -NotePropertyName domain -NotePropertyValue 'general'
    }

    $nodeType = [string]$node.type
    $nodePath = if ($node.PSObject.Properties['path']) { [string]$node.path } else { '' }

    if (($nodeType -eq 'code_file' -or $nodeType -eq 'file_summary' -or $nodeType -eq 'feature' -or $nodeType -eq 'feature_summary') -and -not [string]::IsNullOrWhiteSpace($nodePath)) {
        $node.domain = Get-DomainFromPathSafe -Path $nodePath -DomainRules $DomainRules
        continue
    }

    $domainValue = [string]$node.domain
    if ([string]::IsNullOrWhiteSpace($domainValue)) {
        if (-not [string]::IsNullOrWhiteSpace($nodePath)) {
            $node.domain = Get-DomainFromPathSafe -Path $nodePath -DomainRules $DomainRules
        }
        else {
            $node.domain = 'general'
        }
        continue
    }

    if (Is-PathLikeDomain -Domain $domainValue) {
        if (-not [string]::IsNullOrWhiteSpace($nodePath)) {
            $node.domain = Get-DomainFromPathSafe -Path $nodePath -DomainRules $DomainRules
        }
        else {
            $node.domain = 'general'
        }
    }
}

# 2) Remove all existing domain nodes.
$nodes = @($nodes | Where-Object { [string]$_.type -ne 'domain' })

# 3) Build fresh domain nodes set.
$domainSet = New-Object System.Collections.Generic.HashSet[string]
foreach ($node in $nodes) {
    if (-not $node.PSObject.Properties['domain']) { continue }
    $d = [string]$node.domain
    if ([string]::IsNullOrWhiteSpace($d)) { continue }
    [void]$domainSet.Add($d)
}

foreach ($d in $domainSet) {
    $nodes += [PSCustomObject]@{
        id = "domain:$d"
        type = 'domain'
        title = $d
        text = 'Domain node'
        domain = $d
        path = ''
        tags = @()
        metadata = @{}
    }
}

# 4) Remove all edges touching domain nodes and rebuild domain links.
$nodeIdSet = New-Object System.Collections.Generic.HashSet[string]
foreach ($n in $nodes) { [void]$nodeIdSet.Add([string]$n.id) }

$cleanEdges = New-Object System.Collections.Generic.List[object]
foreach ($edge in $edges) {
    $from = [string]$edge.from
    $to = [string]$edge.to
    if ($from.StartsWith('domain:') -or $to.StartsWith('domain:')) { continue }
    if (-not $nodeIdSet.Contains($from) -or -not $nodeIdSet.Contains($to)) { continue }
    $cleanEdges.Add($edge)
}

foreach ($node in $nodes) {
    $nodeId = [string]$node.id
    if ($nodeId.StartsWith('domain:')) { continue }
    if (-not $node.PSObject.Properties['domain']) { continue }

    $d = [string]$node.domain
    if ([string]::IsNullOrWhiteSpace($d)) { continue }

    $rel = if ([string]$node.type -eq 'decision') { 'decision_for_domain' } else { 'belongs_to_domain' }
    $cleanEdges.Add([PSCustomObject]@{
            from = $nodeId
            relation = $rel
            to = "domain:$d"
            metadata = @{}
        })
}

# 5) Deduplicate edges.
$dedupedEdges = New-Object System.Collections.Generic.List[object]
$seen = New-Object System.Collections.Generic.HashSet[string]
foreach ($edge in $cleanEdges) {
    $key = ([string]$edge.from) + '|' + ([string]$edge.relation) + '|' + ([string]$edge.to)
    if ($seen.Add($key)) {
        $dedupedEdges.Add($edge)
    }
}

# 6) Persist nodes/edges.
Set-Content -Path $nodesPath -Value ''
foreach ($n in $nodes) {
    Add-Content -Path $nodesPath -Value ($n | ConvertTo-Json -Depth 10 -Compress)
}

Set-Content -Path $edgesPath -Value ''
foreach ($e in $dedupedEdges) {
    Add-Content -Path $edgesPath -Value ($e | ConvertTo-Json -Depth 8 -Compress)
}

# 7) Rebuild graph and token index.
$tokenIndex = @{}
foreach ($n in $nodes) {
    $tokenSource = @(
        [string]$n.id,
        [string]$n.type,
        [string]$n.title,
        [string]$n.text,
        [string]$n.domain,
        ((@($n.tags) -join ' '))
    ) -join ' '

    $tokens = [regex]::Matches($tokenSource.ToLowerInvariant(), '[a-z0-9_\-]{2,}') | ForEach-Object { $_.Value }
    foreach ($t in $tokens) {
        if (-not $tokenIndex.ContainsKey($t)) {
            $tokenIndex[$t] = New-Object System.Collections.Generic.List[string]
        }
        if (-not $tokenIndex[$t].Contains([string]$n.id)) {
            $tokenIndex[$t].Add([string]$n.id)
        }
    }
}

$graphObject = [PSCustomObject]@{
    generated_at = (Get-Date).ToString('s')
    project_root = $resolvedRoot.Replace('\\', '/')
    node_count = $nodes.Count
    edge_count = $dedupedEdges.Count
    nodes = $nodes
    edges = $dedupedEdges
}

$graphObject | ConvertTo-Json -Depth 12 | Set-Content -Path $graphPath
$tokenIndex | ConvertTo-Json -Depth 8 | Set-Content -Path $tokenIndexPath

$afterDomains = @($nodes | Where-Object { [string]$_.type -eq 'domain' }).Count
$afterPathLikeDomains = @($nodes | Where-Object {
        [string]$_.type -eq 'domain' -and (Is-PathLikeDomain -Domain ([string]$_.title))
    }).Count

Write-Output 'Hard domain rebuild completed.'
Write-Output ("Domain nodes: before=" + $beforeDomains + " after=" + $afterDomains)
Write-Output ("Path-like domain nodes: before=" + $beforePathLikeDomains + " after=" + $afterPathLikeDomains)
Write-Output ("Nodes=" + $nodes.Count + " Edges=" + $dedupedEdges.Count)
Write-Output ("RAG dir=" + $resolvedRagDir.Replace('\\', '/'))
