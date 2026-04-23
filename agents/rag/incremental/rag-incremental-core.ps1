Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-ChangedPathsFromGit {
    param([string]$ResolvedRoot)

    $gitOutput = @()
    Push-Location $ResolvedRoot
    try {
        $gitOutput = @(git status --porcelain 2>$null)
    }
    catch {
        return @()
    }
    finally {
        Pop-Location
    }

    $paths = New-Object System.Collections.Generic.List[string]
    foreach ($line in $gitOutput) {
        if ([string]::IsNullOrWhiteSpace($line) -or $line.Length -lt 4) { continue }
        $rawPath = $line.Substring(3).Trim()

        if ($rawPath.Contains(' -> ')) {
            foreach ($part in $rawPath.Split(' -> ')) {
                if (-not [string]::IsNullOrWhiteSpace($part)) {
                    $paths.Add($part.Replace('\\', '/'))
                }
            }
            continue
        }

        $paths.Add($rawPath.Replace('\\', '/'))
    }

    return @($paths | Select-Object -Unique)
}

function New-StateFromDisk {
    param([string]$NodesPath, [string]$EdgesPath)

    $state = New-RagState
    $nodes = @(Get-Content -Path $NodesPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_ | ConvertFrom-Json })
    foreach ($node in $nodes) { Add-Node -NodeMap $state.nodeMap -NodeList $state.nodes -Node $node }

    if (Test-Path $EdgesPath) {
        $edges = @(Get-Content -Path $EdgesPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_ | ConvertFrom-Json })
        foreach ($edge in $edges) { $state.edges.Add($edge) }
    }

    return $state
}

function Remove-NodeById {
    param([object]$State, [string]$NodeId)

    if (-not $State.nodeMap.ContainsKey($NodeId)) { return }
    $State.nodeMap.Remove($NodeId) | Out-Null

    $remainingNodes = New-Object System.Collections.Generic.List[object]
    foreach ($node in $State.nodes.ToArray()) {
        if ($node.id -ne $NodeId) { $remainingNodes.Add($node) }
    }

    $remainingEdges = New-Object System.Collections.Generic.List[object]
    foreach ($edge in $State.edges.ToArray()) {
        if ($edge.from -ne $NodeId -and $edge.to -ne $NodeId) { $remainingEdges.Add($edge) }
    }

    $State.nodes = $remainingNodes
    $State.edges = $remainingEdges
}

function Remove-NodesByType {
    param([object]$State, [string[]]$Types)

    foreach ($node in $State.nodes.ToArray()) {
        if ($Types -contains [string]$node.type) {
            Remove-NodeById -State $State -NodeId $node.id
        }
    }
}

function Remove-NodesForPath {
    param([object]$State, [string]$Relative)

    $relativeNorm = $Relative.Replace('\\', '/')
    foreach ($node in $State.nodes.ToArray()) {
        if ([string]::IsNullOrWhiteSpace($node.path)) { continue }
        if ($node.path -eq $relativeNorm) {
            Remove-NodeById -State $State -NodeId $node.id
        }
    }

    Remove-NodeById -State $State -NodeId "summary:file:$relativeNorm"
    Remove-NodeById -State $State -NodeId "summary:feature:$relativeNorm"
}

function Add-DependenciesForCodeNode {
    param([object]$State, [string]$ResolvedRoot, [object]$CodeNode)

    $absolute = Join-Path $ResolvedRoot $CodeNode.path
    if (-not (Test-Path $absolute)) { return }

    $codeNodes = $State.nodes | Where-Object { $_.type -eq 'code_file' }
    $codeNodeMap = @{}
    foreach ($node in $codeNodes) {
        if (-not [string]::IsNullOrWhiteSpace($node.path)) { $codeNodeMap[$node.path] = $node.id }
    }

    $lines = @(Get-Content -Path $absolute)
    foreach ($line in $lines) {
        $imports = New-Object System.Collections.Generic.List[string]
        if ($line -match '^\s*import\s+.*?from\s+["'']([^"'']+)["'']') { $imports.Add($Matches[1]) }
        if ($line -match '^\s*import\s+["'']([^"'']+)["'']') { $imports.Add($Matches[1]) }
        if ($line -match 'require\(["'']([^"'']+)["'']\)') { $imports.Add($Matches[1]) }
        if ($line -match '^\s*from\s+([a-zA-Z0-9_\.]+)\s+import\s+') { $imports.Add($Matches[1]) }
        if ($line -match '^\s*import\s+([a-zA-Z0-9_\.,\s]+)') {
            foreach ($item in $Matches[1].Split(',')) { $imports.Add($item.Trim().Split(' ')[0]) }
        }
        if ($line -match '^\s*using\s+([A-Za-z0-9_\.]+)\s*;') { $imports.Add($Matches[1]) }

        foreach ($importPath in $imports) {
            if ([string]::IsNullOrWhiteSpace($importPath)) { continue }
            $resolved = Resolve-ImportPath -ResolvedRoot $ResolvedRoot -ImporterRelative $CodeNode.path -ImportPath $importPath
            if (-not [string]::IsNullOrWhiteSpace($resolved) -and $codeNodeMap.ContainsKey($resolved)) {
                Add-Edge -EdgeList $State.edges -From $CodeNode.id -Relation 'depends_on_file' -To $codeNodeMap[$resolved] -Metadata @{ import = $importPath }
                continue
            }

            $importFilter = Get-Command -Name Test-IgnoredExternalImport -ErrorAction SilentlyContinue
            if ($importFilter -and (Test-IgnoredExternalImport -ImportPath $importPath)) {
                continue
            }

            $extId = "external:$importPath"
            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $extId -Type 'external_dependency' -Title $importPath -Text 'External dependency' -Tags @('dependency', 'external'))
            Add-Edge -EdgeList $State.edges -From $CodeNode.id -Relation 'depends_on_external' -To $extId -Metadata @{ import = $importPath }
        }
    }
}

function Remove-OrphanedCapabilityNodes {
    param([object]$State)

    $capabilityNodes = @($State.nodes | Where-Object { [string]$_.type -eq 'business_capability' })

    foreach ($capNode in $capabilityNodes) {
        $capId = [string]$capNode.id
        $hasIncomingCapabilityEdge = $false

        foreach ($edge in $State.edges) {
            $relationType = [string]$edge.relation
            if (($relationType -eq 'supports_capability' -or $relationType -eq 'validates_capability' -or $relationType -eq 'shapes_capability') -and
                [string]$edge.to -eq $capId) {
                $hasIncomingCapabilityEdge = $true
                break
            }
        }

        if (-not $hasIncomingCapabilityEdge) {
            Remove-NodeById -State $State -NodeId $capId
        }
    }
}
