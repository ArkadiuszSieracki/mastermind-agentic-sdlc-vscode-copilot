Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'rag-common.ps1')

function Get-RagSourceCodeExtensions {
    return @('.ts', '.tsx', '.js', '.jsx', '.cs', '.py')
}

function Test-RagSourceCodeExtension {
    param([string]$Extension)

    if ([string]::IsNullOrWhiteSpace($Extension)) {
        return $false
    }

    return (Get-RagSourceCodeExtensions) -contains $Extension.ToLowerInvariant()
}

function Test-RagIgnoredRelativePath {
    param([string]$RelativePath)

    $normalized = [string]$RelativePath
    if ([string]::IsNullOrWhiteSpace($normalized)) {
        return $true
    }

    $normalized = $normalized.Replace('\\', '/').Trim()
    while ($normalized.StartsWith('./')) {
        $normalized = $normalized.Substring(2)
    }
    $normalized = $normalized.TrimStart('/')
    if ([string]::IsNullOrWhiteSpace($normalized)) {
        return $true
    }

    if ($normalized -match '(^|/)(\.git|\.vs|\.idea|node_modules|obj|bin|dist|build|coverage|htmlcov|__pycache__|\.pytest_cache|\.mypy_cache|\.ruff_cache|\.tmp|TestResults)(/|$)') { return $true }
    if ($normalized -match '(^|/)(\.venv[^/]*|venv|env)(/|$)') { return $true }
    if ($normalized -match '^\.mastermind/(nodes\.jsonl|edges\.jsonl|graph\.json|token-index\.json|full-build\.marker|\.write\.lock)$') { return $true }
    if ($normalized -match '^\.github/agents/diagnostics/') { return $true }
    if ($normalized -match '^docs/wiki-pack/') { return $true }
    if ($normalized -match '^docker-data/') { return $true }
    if ($normalized -match '\.(pyc|pyo|pyd|dll|exe|pdb|cache)$') { return $true }

    return $false
}

function Test-RagIndexableRelativePath {
    param([string]$RelativePath)

    return -not (Test-RagIgnoredRelativePath -RelativePath $RelativePath)
}

function Test-RagSourceCodeRelativePath {
    param([string]$RelativePath)

    if (-not (Test-RagIndexableRelativePath -RelativePath $RelativePath)) {
        return $false
    }

    return Test-RagSourceCodeExtension -Extension ([System.IO.Path]::GetExtension($RelativePath))
}

function Get-RagIndexableFiles {
    param(
        [string]$ResolvedRoot,
        [int]$MaxFiles = 0
    )

    $files = @(Get-ChildItem -Path $ResolvedRoot -Recurse -File -ErrorAction SilentlyContinue | Where-Object {
            $relative = To-RelativePath -Root $ResolvedRoot -Path $_.FullName
            Test-RagIndexableRelativePath -RelativePath $relative
        } | Sort-Object FullName)

    return $files
}

function New-RagFileNodeData {
    param(
        [string]$ResolvedRoot,
        [string]$AbsolutePath,
        [string]$RelativePath = ''
    )

    $relative = if ([string]::IsNullOrWhiteSpace($RelativePath)) { To-RelativePath -Root $ResolvedRoot -Path $AbsolutePath } else { $RelativePath.Replace('\', '/') }
    $item = Get-Item -LiteralPath $AbsolutePath -ErrorAction Stop
    $extension = [System.IO.Path]::GetExtension($relative).ToLowerInvariant()
    $isSourceCode = Test-RagSourceCodeExtension -Extension $extension
    $bytes = [int64]$item.Length
    $lineCount = if ($isSourceCode) { Get-PhysicalLineCount -Path $AbsolutePath } else { 0 }
    $domain = Get-DomainFromRelativePath -RelativePath $relative
    $nodeText = if ($isSourceCode) {
        "ext=$extension lines=$lineCount bytes=$bytes"
    }
    else {
        "ext=$extension bytes=$bytes"
    }

    $metadata = [ordered]@{
        hash = Get-FileContentHash -Path $AbsolutePath
        extension = $extension
        bytes = $bytes
        is_source_code = $isSourceCode
    }
    if ($isSourceCode) {
        $metadata.lines = $lineCount
    }

    $tags = @('code', $(if ([string]::IsNullOrWhiteSpace($extension)) { 'noext' } else { $extension.TrimStart('.') }))

    return [PSCustomObject]@{
        node = (New-Node -Id "file:$relative" -Type 'code_file' -Title $relative -Text $nodeText -Domain $domain -Path $relative -Tags $tags -Metadata $metadata)
        domain = $domain
        is_source_code = $isSourceCode
    }
}

function Add-RagFileNode {
    param(
        [object]$State,
        [string]$ResolvedRoot,
        [string]$AbsolutePath,
        [string]$RelativePath = ''
    )

    $nodeData = New-RagFileNodeData -ResolvedRoot $ResolvedRoot -AbsolutePath $AbsolutePath -RelativePath $RelativePath
    Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node $nodeData.node

    $domainId = "domain:$($nodeData.domain)"
    Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $domainId -Type 'domain' -Title $nodeData.domain -Text 'Domain node' -Domain $nodeData.domain)
    Add-Edge -EdgeList $State.edges -From $nodeData.node.id -Relation 'belongs_to_domain' -To $domainId

    return $nodeData
}