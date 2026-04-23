Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'rag-incremental-core.ps1')

function Invoke-SelectiveRagRebuild-NormalizeDomains {
    param([PSCustomObject]$State)
    # Normalize domains from path for file-backed nodes and sanitize legacy values.
    foreach ($node in $State.nodes.ToArray()) {
        if (-not $node.PSObject.Properties['domain']) { continue }
        $nodeType = [string]$node.type
        $nodePath = if ($node.PSObject.Properties['path']) { [string]$node.path } else { '' }
        if (($nodeType -eq 'code_file' -or $nodeType -eq 'file_summary' -or $nodeType -eq 'feature' -or $nodeType -eq 'feature_summary') -and -not [string]::IsNullOrWhiteSpace($nodePath)) {
            $node.domain = Get-DomainFromRelativePath -RelativePath $nodePath
            continue
        }
        $domainValue = [string]$node.domain
        if ([string]::IsNullOrWhiteSpace($domainValue)) { continue }
        if ($domainValue -match '[\\/]' -or $domainValue -match '\.[a-zA-Z]{1,6}$') {
            if (-not [string]::IsNullOrWhiteSpace($nodePath)) {
                $node.domain = Get-DomainFromRelativePath -RelativePath $nodePath
            } else {
                $node.domain = 'general'
            }
        }
    }
    # Rebuild domain nodes from current node.domain values (drop all stale domain artifacts).
    foreach ($domainNode in @($State.nodes | Where-Object { [string]$_.type -eq 'domain' })) {
        Remove-NodeById -State $State -NodeId ([string]$domainNode.id)
    }
    foreach ($node in $State.nodes.ToArray()) {
        if ([string]$node.type -eq 'domain') { continue }
        if (-not $node.PSObject.Properties['domain']) { continue }
        $domainValue = [string]$node.domain
        if ([string]::IsNullOrWhiteSpace($domainValue)) { continue }
        if ($domainValue -match '[\\/]' -or $domainValue -match '\.[a-zA-Z]{1,6}$') {
            if (-not [string]::IsNullOrWhiteSpace([string]$node.path)) {
                $domainValue = Get-DomainFromRelativePath -RelativePath ([string]$node.path)
                $node.domain = $domainValue
            } else {
                $domainValue = 'general'
                $node.domain = $domainValue
            }
        }
        $domainId = "domain:$domainValue"
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $domainId -Type 'domain' -Title $domainValue -Text 'Domain node' -Domain $domainValue)
        $relation = if ([string]$node.type -eq 'decision') { 'decision_for_domain' } else { 'belongs_to_domain' }
        Add-Edge -EdgeList $State.edges -From ([string]$node.id) -Relation $relation -To $domainId
    }
}

function Invoke-SelectiveRagRebuild-Index {
    param([PSCustomObject]$State, [string]$ResolvedRoot, [int]$MaxCodeFiles, [string[]]$PreviousIndexedCodePaths)
    $toRemove = @($State.nodes.ToArray() | Where-Object {
        if ([string]$_.type -eq 'external_dependency') { return $true }
        if ([string]$_.type -ne 'code_file') { return $false }
        if ($null -eq $_.metadata) { return $false }
        return $null -ne $_.metadata.PSObject.Properties['extension']
    })
    foreach ($node in $toRemove) { Remove-NodeById -State $State -NodeId ([string]$node.id) }
    Add-CodeNodes -State $State -ResolvedRoot $ResolvedRoot -MaxCodeFiles $MaxCodeFiles
    # Defensive reconciliation: make sure every code file that exists on disk has a code_file node.
    $roots = @(Get-ConfiguredCodeRoots -ResolvedRoot $ResolvedRoot)
    $extensions = @('.ts', '.tsx', '.js', '.jsx', '.cs', '.py')
    foreach ($codeRoot in $roots) {
        $absoluteCodeRoot = Resolve-AbsolutePath -BaseRoot $ResolvedRoot -Path $codeRoot
        if (-not (Test-Path $absoluteCodeRoot)) { continue }
        $filesOnDisk = Get-ChildItem -Path $absoluteCodeRoot -Recurse -File -ErrorAction SilentlyContinue | Where-Object {
            $relative = To-RelativePath -Root $ResolvedRoot -Path $_.FullName
            $relativeLower = $relative.ToLowerInvariant()
            if ($extensions -notcontains $_.Extension.ToLowerInvariant()) { return $false }
            if ($relativeLower -match '/(obj|bin|node_modules|dist|build|coverage)/') { return $false }
            if ($relativeLower -match '/migrations/.*\.designer\.cs$') { return $false }
            if ($relativeLower -match '\.(assemblyinfo|assemblyattributes|globalusings\.g)\.cs$') { return $false }
            return $true
        }
        foreach ($fileOnDisk in $filesOnDisk) {
            $relativePath = To-RelativePath -Root $ResolvedRoot -Path $fileOnDisk.FullName
            $nodeId = "file:$relativePath"
            if ($State.nodeMap.ContainsKey($nodeId)) { continue }
            $domain = Get-DomainFromRelativePath -RelativePath $relativePath
            $lines = Get-PhysicalLineCount -Path $fileOnDisk.FullName
            $hash = Get-FileContentHash -Path $fileOnDisk.FullName
            $codeNode = New-Node -Id $nodeId -Type 'code_file' -Title $relativePath -Text "ext=$($fileOnDisk.Extension) lines=$lines" -Domain $domain -Path $relativePath -Tags @('code', $fileOnDisk.Extension.TrimStart('.')) -Metadata @{ lines = $lines; extension = $fileOnDisk.Extension; hash = $hash }
            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node $codeNode
            $domainId = "domain:$domain"
            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $domainId -Type 'domain' -Title $domain -Text 'Domain node' -Domain $domain)
            Add-Edge -EdgeList $State.edges -From $codeNode.id -Relation 'belongs_to_domain' -To $domainId
        }
    }
    Add-CodeDependencyEdges -State $State -ResolvedRoot $ResolvedRoot
    foreach ($relativePath in $PreviousIndexedCodePaths) {
        $normalizedPath = $relativePath.Replace('\\', '/')
        $nodeId = "file:$normalizedPath"
        if ($State.nodeMap.ContainsKey($nodeId)) { continue }
        $absolutePath = Join-Path $ResolvedRoot $normalizedPath
        if (-not (Test-Path $absolutePath)) { continue }
        $extension = [System.IO.Path]::GetExtension($absolutePath)
        if (@('.ts', '.tsx', '.js', '.jsx', '.cs', '.py') -notcontains $extension.ToLowerInvariant()) { continue }
        $domain = Get-DomainFromRelativePath -RelativePath $normalizedPath
        $lines = Get-PhysicalLineCount -Path $absolutePath
        $hash = Get-FileContentHash -Path $absolutePath
        $restoredCodeNode = New-Node -Id $nodeId -Type 'code_file' -Title $normalizedPath -Text "ext=$extension lines=$lines" -Domain $domain -Path $normalizedPath -Tags @('code', $extension.TrimStart('.')) -Metadata @{ lines = $lines; extension = $extension; hash = $hash }
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node $restoredCodeNode
        $domainId = "domain:$domain"
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $domainId -Type 'domain' -Title $domain -Text 'Domain node' -Domain $domain)
        Add-Edge -EdgeList $State.edges -From $restoredCodeNode.id -Relation 'belongs_to_domain' -To $domainId
        Add-DependenciesForCodeNode -State $State -ResolvedRoot $ResolvedRoot -CodeNode $restoredCodeNode
    }
}

function Invoke-SelectiveRagRebuild {
    param(
        [string]$ResolvedRoot,
        [string]$ResolvedOutputDir,
        [int]$MaxCodeFiles,
        [ValidateSet('index', 'summaries', 'index-and-summaries')]
        [string]$Scope
    )

    $nodesPath = Join-Path $ResolvedOutputDir 'nodes.jsonl'
    $edgesPath = Join-Path $ResolvedOutputDir 'edges.jsonl'

    if (-not (Test-Path $nodesPath) -or -not (Test-Path $edgesPath)) {
        return [PSCustomObject]@{ mode = 'fallback-full'; reason = 'missing-rag-files'; scope = $Scope }
    }

    $state = New-StateFromDisk -NodesPath $nodesPath -EdgesPath $edgesPath

    Invoke-SelectiveRagRebuild-NormalizeDomains -State $state

    $previousIndexedCodePaths = @($state.nodes | Where-Object {
            [string]$_.type -eq 'code_file' -and
            -not [string]::IsNullOrWhiteSpace([string]$_.path)
        } | ForEach-Object { [string]$_.path }) | Select-Object -Unique

    if ($Scope -eq 'index' -or $Scope -eq 'index-and-summaries') {
        Invoke-SelectiveRagRebuild-Index -State $state -ResolvedRoot $ResolvedRoot -MaxCodeFiles $MaxCodeFiles -PreviousIndexedCodePaths $previousIndexedCodePaths
    }

    if ($Scope -eq 'summaries' -or $Scope -eq 'index-and-summaries') {
        Remove-NodesByType -State $state -Types @('file_summary', 'feature_summary', 'business_capability')
        foreach ($legacyCapability in @($state.nodes | Where-Object { [string]$_.id -like 'capability:*:*' })) {
            Remove-NodeById -State $state -NodeId ([string]$legacyCapability.id)
        }
        Add-FeatureNodes -State $state -ResolvedRoot $ResolvedRoot
        Add-SemanticNodes -State $state -ResolvedRoot $ResolvedRoot
    }

    # Refresh hashes for change-set reference nodes (workflow files tracked by workflow-knowledge-nodes);
    # these go stale when agent scripts are modified. Selective rebuild updates hashes in place.
    foreach ($refNode in $state.nodes.ToArray()) {
        if ([string]$refNode.type -ne 'code_file') { continue }
        if ([string]::IsNullOrWhiteSpace([string]$refNode.path)) { continue }
        if ($null -eq $refNode.metadata) { continue }

        $hashProp = $refNode.metadata.PSObject.Properties['hash']
        if ($null -eq $hashProp) { continue }
        if ($null -ne $refNode.metadata.PSObject.Properties['extension']) { continue }

        $absolute = Join-Path $ResolvedRoot ([string]$refNode.path)
        if (-not (Test-Path -Path $absolute -PathType Leaf)) { continue }

        $freshHash = Get-FileContentHash -Path $absolute
        $refNode.metadata.hash = $freshHash
    }

    Remove-OrphanedCapabilityNodes -State $state

    $tokenIndex = Build-TokenIndex -Nodes $state.nodes
    $pathsOut = Write-RagOutputs -ResolvedOutputDir $ResolvedOutputDir -ResolvedRoot $ResolvedRoot -Nodes $state.nodes -Edges $state.edges -TokenIndex $tokenIndex

    return [PSCustomObject]@{
        mode = 'selective'
        scope = $Scope
        node_count = $state.nodes.Count
        edge_count = $state.edges.Count
        files = @(
            (To-RelativePath -Root $ResolvedRoot -Path $pathsOut.nodesPath),
            (To-RelativePath -Root $ResolvedRoot -Path $pathsOut.edgesPath),
            (To-RelativePath -Root $ResolvedRoot -Path $pathsOut.graphPath),
            (To-RelativePath -Root $ResolvedRoot -Path $pathsOut.tokenIndexPath)
        )
    }
}
