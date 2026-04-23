Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Resolve-ImportPath {
    param(
        [string]$ResolvedRoot,
        [string]$ImporterRelative,
        [string]$ImportPath
    )

    if ($ImportPath.StartsWith('@/')) {
        $frontendSourceRoot = (Get-ConfiguredFrontendSourceRoot -ResolvedRoot $ResolvedRoot).TrimEnd('/')
        $base = "$frontendSourceRoot/$($ImportPath.Substring(2))"
        return Resolve-CandidateRelativePath -ResolvedRoot $ResolvedRoot -BaseRelative $base
    }

    if (-not $ImportPath.StartsWith('./') -and -not $ImportPath.StartsWith('../')) {
        return ''
    }

    $importerDir = [System.IO.Path]::GetDirectoryName($ImporterRelative).Replace('\\', '/')
    $combined = [System.IO.Path]::GetFullPath((Join-Path $ResolvedRoot (Join-Path $importerDir $ImportPath))).Replace('\\', '/')
    $rootNormalized = $ResolvedRoot.Replace('\\', '/')
    if (-not $combined.StartsWith($rootNormalized, [System.StringComparison]::OrdinalIgnoreCase)) {
        return ''
    }

    $relative = $combined.Substring($rootNormalized.Length).TrimStart('/')
    return Resolve-CandidateRelativePath -ResolvedRoot $ResolvedRoot -BaseRelative $relative
}

function Resolve-CandidateRelativePath {
    param(
        [string]$ResolvedRoot,
        [string]$BaseRelative
    )

    $candidates = @(
        $BaseRelative,
        "$BaseRelative.ts",
        "$BaseRelative.tsx",
        "$BaseRelative.js",
        "$BaseRelative.jsx",
        "$BaseRelative.py",
        "$BaseRelative.cs",
        "$BaseRelative/index.ts",
        "$BaseRelative/index.tsx",
        "$BaseRelative/index.js",
        "$BaseRelative/index.jsx"
    )

    foreach ($candidate in $candidates) {
        $absolute = Join-Path $ResolvedRoot $candidate
        if (Test-Path $absolute) {
            return $candidate.Replace('\\', '/')
        }
    }

    return ''
}

function Test-IgnoredExternalImport {
    param([string]$ImportPath)

    if ([string]::IsNullOrWhiteSpace($ImportPath)) {
        return $true
    }

    $normalized = $ImportPath.ToLowerInvariant()
    if ($normalized -match '^@/assets/') { return $true }
    if ($normalized -match '\?(react|url|raw)$') { return $true }
    if ($normalized -match '\.(svg|png|jpg|jpeg|gif|webp|ico)(\?.*)?$') { return $true }
    if ($normalized -match '^(avatars_|rooms_|quality_)') { return $true }

    return $false
}

function Add-CodeDependencyEdges {
    param(
        [object]$State,
        [string]$ResolvedRoot
    )

    $codeNodes = $State.nodes | Where-Object {
        if ([string]$_.type -ne 'code_file') { return $false }
        if ([string]::IsNullOrWhiteSpace([string]$_.path)) { return $false }

        # Dependency scan applies only to indexed source files.
        if ($null -eq $_.metadata) { return $false }
        $extensionProperty = $_.metadata.PSObject.Properties['extension']
        if ($null -eq $extensionProperty) { return $false }
        $extension = [string]$extensionProperty.Value
        if ([string]::IsNullOrWhiteSpace($extension)) { return $false }

        return @('.ts', '.tsx', '.js', '.jsx', '.cs', '.py') -contains $extension.ToLowerInvariant()
    }
    $codeNodeMap = @{}
    foreach ($codeNode in $codeNodes) { $codeNodeMap[$codeNode.path] = $codeNode.id }

    foreach ($codeNode in $codeNodes) {
        $absolute = Join-Path $ResolvedRoot $codeNode.path
        if (-not (Test-Path -Path $absolute -PathType Leaf)) {
            throw "Dependency scan expected a file but got non-file path: $absolute"
        }

        $lines = @(Get-Content -Path $absolute -ErrorAction Stop)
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
                $resolved = Resolve-ImportPath -ResolvedRoot $ResolvedRoot -ImporterRelative $codeNode.path -ImportPath $importPath
                if (-not [string]::IsNullOrWhiteSpace($resolved) -and $codeNodeMap.ContainsKey($resolved)) {
                    Add-Edge -EdgeList $State.edges -From $codeNode.id -Relation 'depends_on_file' -To $codeNodeMap[$resolved] -Metadata @{ import = $importPath }
                    continue
                }

                if (Test-IgnoredExternalImport -ImportPath $importPath) {
                    continue
                }

                $extId = "external:$importPath"
                Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $extId -Type 'external_dependency' -Title $importPath -Text 'External dependency' -Tags @('dependency', 'external'))
                Add-Edge -EdgeList $State.edges -From $codeNode.id -Relation 'depends_on_external' -To $extId -Metadata @{ import = $importPath }
            }
        }
    }
}