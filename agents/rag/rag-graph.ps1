Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$edgeDedupVariable = Get-Variable -Name EdgeDedupCache -Scope Script -ErrorAction SilentlyContinue
if ($null -eq $edgeDedupVariable -or $null -eq $edgeDedupVariable.Value) {
    $script:EdgeDedupCache = @{}
}

function New-Node {
    param(
        [string]$Id,
        [string]$Type,
        [string]$Title,
        [string]$Text = '',
        [string]$Domain = '',
        [string]$Path = '',
        [string[]]$Tags = @(),
        [hashtable]$Metadata = @{}
    )

    if ($Domain -ne '' -and $Domain -match '[/\\]') {
        Write-Warning "RAG-DOMAIN-GUARD: path-like domain detected on node '$Id' (type=$Type): '$Domain'. Use Get-DomainFromRelativePath or fix the caller."
    }

    return [PSCustomObject]@{
        id = $Id
        type = $Type
        title = $Title
        text = $Text
        domain = $Domain
        path = $Path
        tags = @($Tags)
        metadata = $Metadata
    }
}

function Add-Node {
    param(
        [System.Collections.Generic.Dictionary[string, object]]$NodeMap,
        [System.Collections.Generic.List[object]]$NodeList,
        [object]$Node
    )

    if ($NodeMap.ContainsKey($Node.id)) {
        return
    }

    $NodeMap[$Node.id] = $Node
    $NodeList.Add($Node)
}

function Add-Edge {
    param(
        [System.Collections.Generic.List[object]]$EdgeList,
        [string]$From,
        [string]$Relation,
        [string]$To,
        [hashtable]$Metadata = @{}
    )

    # Guard: deduplicate edge in O(1) using per-list cache.
    $key = "$From||$Relation||$To"
    $edgeListId = [System.Runtime.CompilerServices.RuntimeHelpers]::GetHashCode($EdgeList)

    if (-not $script:EdgeDedupCache.ContainsKey($edgeListId)) {
        $seedSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
        foreach ($existing in @($EdgeList)) {
            $existingKey = "$([string]$existing.from)||$([string]$existing.relation)||$([string]$existing.to)"
            $null = $seedSet.Add($existingKey)
        }
        $script:EdgeDedupCache[$edgeListId] = $seedSet
    }

    $edgeSet = $script:EdgeDedupCache[$edgeListId]
    if ($edgeSet.Contains($key)) {
        return
    }

    $null = $edgeSet.Add($key)
    $EdgeList.Add([PSCustomObject]@{
            from = $From
            relation = $Relation
            to = $To
            metadata = $Metadata
        })
}

function New-RagState {
    $guardChecks = @(
        'bdd-duplicate-step-definitions',
        'bdd-world-state-in-context-only',
        'bdd-no-generic-step-phrases',
        'style-guard-no-sx',
        'style-guard-no-styled-html-tags',
        'i18n-guard-no-fallback-strings',
        'file-size-under-200-lines',
        'test-target-guard-feature-files',
        'powershell-syntax-parse',
        'python-syntax-compile',
        'dotnet-build-targeted',
        'frontend-lint-targeted'
    )

    $state = [PSCustomObject]@{
        nodes = (New-Object System.Collections.Generic.List[object])
        edges = (New-Object System.Collections.Generic.List[object])
        nodeMap = (New-Object 'System.Collections.Generic.Dictionary[string, object]')
        guardChecks = $guardChecks
    }

    $stateEdgeListId = [System.Runtime.CompilerServices.RuntimeHelpers]::GetHashCode($state.edges)
    $script:EdgeDedupCache[$stateEdgeListId] = (New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal))

    return $state
}
