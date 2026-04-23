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

function Is-PathLike {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) { return $false }
    return ($Value -match '[/\\]')
}

function Get-Tokens {
    param([string]$Text)

    $matches = [regex]::Matches($Text.ToLowerInvariant(), '[a-z0-9_\-]{2,}')
    return @($matches | ForEach-Object { $_.Value })
}

$resolvedRoot = (Resolve-Path $ProjectRoot).Path
$resolvedRag = if ([System.IO.Path]::IsPathRooted($RagDir)) { $RagDir } else { Join-Path $resolvedRoot $RagDir }

$nodesPath = Join-Path $resolvedRag 'nodes.jsonl'
$edgesPath = Join-Path $resolvedRag 'edges.jsonl'
$graphPath = Join-Path $resolvedRag 'graph.json'
$tokenIndexPath = Join-Path $resolvedRag 'token-index.json'

if (-not (Test-Path $nodesPath) -or -not (Test-Path $edgesPath)) {
    throw "Missing RAG files: $nodesPath or $edgesPath"
}

$nodes = @(Get-Content -Path $nodesPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_ | ConvertFrom-Json })
$edges = @(Get-Content -Path $edgesPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_ | ConvertFrom-Json })

$beforeDomainTotal = @($nodes | Where-Object { [string]$_.type -eq 'domain' }).Count
$beforeDomainPathLike = @($nodes | Where-Object { [string]$_.type -eq 'domain' -and (Is-PathLike -Value ([string]$_.title)) }).Count
$beforeCodePathLikeDomain = @($nodes | Where-Object { [string]$_.type -eq 'code_file' -and (Is-PathLike -Value ([string]$_.domain)) }).Count
$beforeSummaryPathLikeDomain = @($nodes | Where-Object { [string]$_.type -eq 'file_summary' -and (Is-PathLike -Value ([string]$_.domain)) }).Count

foreach ($node in $nodes) {
    if (-not $node.PSObject.Properties['domain']) {
        $node | Add-Member -NotePropertyName domain -NotePropertyValue 'general'
    }

    $type = [string]$node.type
    $path = if ($node.PSObject.Properties['path']) { [string]$node.path } else { '' }

    if (($type -eq 'code_file' -or $type -eq 'file_summary' -or $type -eq 'feature' -or $type -eq 'feature_summary') -and -not [string]::IsNullOrWhiteSpace($path)) {
        $node.domain = Get-DomainFromPathSafe -Path $path -DomainRules $DomainRules
        continue
    }

    $d = [string]$node.domain
    if ([string]::IsNullOrWhiteSpace($d)) {
        if (-not [string]::IsNullOrWhiteSpace($path)) {
            $node.domain = Get-DomainFromPathSafe -Path $path -DomainRules $DomainRules
        }
        else {
            $node.domain = 'general'
        }
        continue
    }

    if (Is-PathLike -Value $d) {
        if (-not [string]::IsNullOrWhiteSpace($path)) {
            $node.domain = Get-DomainFromPathSafe -Path $path -DomainRules $DomainRules
        }
        else {
            $node.domain = 'general'
        }
    }
}

$nodes = @($nodes | Where-Object { [string]$_.type -ne 'domain' })

$domains = New-Object System.Collections.Generic.HashSet[string]
foreach ($n in $nodes) {
    if (-not $n.PSObject.Properties['domain']) { continue }
    $d = [string]$n.domain
    if ([string]::IsNullOrWhiteSpace($d)) { continue }
    [void]$domains.Add($d)
}

foreach ($d in $domains) {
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

$nodeMap = New-Object 'System.Collections.Generic.Dictionary[string, object]'
foreach ($n in $nodes) {
    $nodeMap[[string]$n.id] = $n
}

$rebuiltEdges = New-Object System.Collections.Generic.List[object]
foreach ($e in $edges) {
    $from = [string]$e.from
    $to = [string]$e.to
    if ($from.StartsWith('domain:') -or $to.StartsWith('domain:')) { continue }
    if (-not $nodeMap.ContainsKey($from) -or -not $nodeMap.ContainsKey($to)) { continue }
    $rebuiltEdges.Add($e)
}

foreach ($n in $nodes) {
    $id = [string]$n.id
    if ($id.StartsWith('domain:')) { continue }
    if (-not $n.PSObject.Properties['domain']) { continue }

    $d = [string]$n.domain
    if ([string]::IsNullOrWhiteSpace($d)) { continue }

    $relation = if ([string]$n.type -eq 'decision') { 'decision_for_domain' } else { 'belongs_to_domain' }
    $rebuiltEdges.Add([PSCustomObject]@{
            from = $id
            relation = $relation
            to = "domain:$d"
            metadata = @{}
        })
}

$seen = New-Object System.Collections.Generic.HashSet[string]
$dedupEdges = New-Object System.Collections.Generic.List[object]
foreach ($e in $rebuiltEdges) {
    $k = ([string]$e.from) + '|' + ([string]$e.relation) + '|' + ([string]$e.to)
    if ($seen.Add($k)) { $dedupEdges.Add($e) }
}

Set-Content -Path $nodesPath -Value ''
foreach ($n in $nodes) {
    Add-Content -Path $nodesPath -Value ($n | ConvertTo-Json -Depth 10 -Compress)
}

Set-Content -Path $edgesPath -Value ''
foreach ($e in $dedupEdges) {
    Add-Content -Path $edgesPath -Value ($e | ConvertTo-Json -Depth 8 -Compress)
}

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

    foreach ($t in (Get-Tokens -Text $tokenSource)) {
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
    project_root = $resolvedRoot.Replace('\', '/')
    node_count = $nodes.Count
    edge_count = $dedupEdges.Count
    nodes = $nodes
    edges = $dedupEdges
}

$graphObject | ConvertTo-Json -Depth 12 | Set-Content -Path $graphPath
$tokenIndex | ConvertTo-Json -Depth 8 | Set-Content -Path $tokenIndexPath

$afterDomainTotal = @($nodes | Where-Object { [string]$_.type -eq 'domain' }).Count
$afterDomainPathLike = @($nodes | Where-Object { [string]$_.type -eq 'domain' -and (Is-PathLike -Value ([string]$_.title)) }).Count
$afterCodePathLikeDomain = @($nodes | Where-Object { [string]$_.type -eq 'code_file' -and (Is-PathLike -Value ([string]$_.domain)) }).Count
$afterSummaryPathLikeDomain = @($nodes | Where-Object { [string]$_.type -eq 'file_summary' -and (Is-PathLike -Value ([string]$_.domain)) }).Count

Write-Output 'RAG domain repair completed.'
Write-Output ("domain_total: before=" + $beforeDomainTotal + " after=" + $afterDomainTotal)
Write-Output ("domain_path_like: before=" + $beforeDomainPathLike + " after=" + $afterDomainPathLike)
Write-Output ("code_file.path_like_domain: before=" + $beforeCodePathLikeDomain + " after=" + $afterCodePathLikeDomain)
Write-Output ("file_summary.path_like_domain: before=" + $beforeSummaryPathLikeDomain + " after=" + $afterSummaryPathLikeDomain)
Write-Output ("nodes=" + $nodes.Count + " edges=" + $dedupEdges.Count)

if ($beforeDomainPathLike -gt 0 -and $afterDomainPathLike -ge $beforeDomainPathLike) {
    throw ("Repair had no effect on domain_path_like (before=" + $beforeDomainPathLike + ", after=" + $afterDomainPathLike + ").")
}
