param(
    [string]$ProjectRoot = '.',
    [string]$RagDir = '.mastermind',
    [string[]]$ChangedFiles = @(),
    [int]$MaxItems = 30,
    [switch]$EmitJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$resolvedRoot = (Resolve-Path $ProjectRoot).Path
$resolvedRag = if ([System.IO.Path]::IsPathRooted($RagDir)) { $RagDir } else { Join-Path $resolvedRoot $RagDir }
$nodesPath = Join-Path $resolvedRag 'nodes.jsonl'
$edgesPath = Join-Path $resolvedRag 'edges.jsonl'

if (-not (Test-Path $nodesPath) -or -not (Test-Path $edgesPath)) {
    throw 'Missing RAG graph files. Run build-rag-graph.ps1 first.'
}

if ($ChangedFiles.Count -eq 0) {
    $status = & git -C $resolvedRoot status --porcelain
    foreach ($line in $status) {
        if ($line.Length -lt 4) { continue }
        $path = $line.Substring(3).Trim().Replace('\\', '/')
        if (-not [string]::IsNullOrWhiteSpace($path)) {
            $ChangedFiles += $path
        }
    }
}

$ChangedFiles = @($ChangedFiles | Select-Object -Unique)
$nodes = Get-Content -Path $nodesPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_ | ConvertFrom-Json }
$edges = Get-Content -Path $edgesPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_ | ConvertFrom-Json }

$nodeById = @{}
foreach ($node in $nodes) { $nodeById[$node.id] = $node }

$seedIds = New-Object System.Collections.Generic.HashSet[string]
foreach ($file in $ChangedFiles) {
    $fileId = "file:$file"
    if ($nodeById.ContainsKey($fileId)) {
        [void]$seedIds.Add($fileId)
    }
}

$selectedIds = New-Object System.Collections.Generic.HashSet[string]
foreach ($id in $seedIds) { [void]$selectedIds.Add($id) }

$targetRelations = @('has_summary', 'supports_capability', 'validates_capability', 'shapes_capability', 'relates_to_file', 'relates_to_feature', 'implemented_by_step')
foreach ($edge in $edges) {
    if ($targetRelations -notcontains [string]$edge.relation) { continue }
    if ($seedIds.Contains([string]$edge.from) -or $seedIds.Contains([string]$edge.to)) {
        [void]$selectedIds.Add([string]$edge.from)
        [void]$selectedIds.Add([string]$edge.to)
    }
}

$selectedNodes = New-Object System.Collections.Generic.List[object]
foreach ($id in $selectedIds) {
    if ($nodeById.ContainsKey($id)) {
        $selectedNodes.Add($nodeById[$id])
    }
}

$ordered = $selectedNodes |
    Sort-Object @{ Expression = { if ($_.type -eq 'business_capability') { 1 } elseif ($_.type -like '*summary') { 2 } elseif ($_.type -eq 'decision') { 3 } else { 4 } } }, @{ Expression = 'id'; Descending = $false } |
    Select-Object -First $MaxItems

$pack = [PSCustomObject]@{
    changed_files = $ChangedFiles
    item_count = @($ordered).Count
    items = @($ordered | ForEach-Object {
            [PSCustomObject]@{
                id = $_.id
                type = $_.type
                title = $_.title
                domain = $_.domain
                text = $_.text
                path = $_.path
            }
        })
}

if ($EmitJson) {
    $pack | ConvertTo-Json -Depth 6
}
else {
    Write-Output 'RAG CONTEXT PACK'
    Write-Output "changed_files=$($ChangedFiles.Count) items=$($pack.item_count)"
    foreach ($item in $pack.items) {
        $domain = if ([string]::IsNullOrWhiteSpace($item.domain)) { 'na' } else { $item.domain }
        Write-Output "- [$($item.type)] ($domain) $($item.id)"
    }
}
