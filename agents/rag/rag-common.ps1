Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Resolve-AbsolutePath {
    param(
        [string]$BaseRoot,
        [string]$Path
    )

    $hasWildcard = $Path -match '[\*\?]'

    if ([System.IO.Path]::IsPathRooted($Path)) {
        if ($hasWildcard) {
            return $Path
        }

        return [System.IO.Path]::GetFullPath($Path)
    }

    $combined = Join-Path $BaseRoot $Path
    if ($hasWildcard) {
        return $combined
    }

    return [System.IO.Path]::GetFullPath($combined)
}

function To-RelativePath {
    param(
        [string]$Root,
        [string]$Path
    )

    if ([string]::IsNullOrWhiteSpace($Root) -or [string]::IsNullOrWhiteSpace($Path)) {
        return $Path
    }

    $fullRoot = [System.IO.Path]::GetFullPath($Root)
    $fullPath = [System.IO.Path]::GetFullPath($Path)

    $rootWithTrailingSep = if ($fullRoot.EndsWith([System.IO.Path]::DirectorySeparatorChar) -or $fullRoot.EndsWith([System.IO.Path]::AltDirectorySeparatorChar)) {
        $fullRoot
    }
    else {
        "$fullRoot$([System.IO.Path]::DirectorySeparatorChar)"
    }

    $rootUri = [System.Uri]::new($rootWithTrailingSep)
    $pathUri = [System.Uri]::new($fullPath)

    if ($rootUri.IsBaseOf($pathUri)) {
        $relativeUri = $rootUri.MakeRelativeUri($pathUri)
        return [System.Uri]::UnescapeDataString($relativeUri.ToString()).Replace('\', '/')
    }

    return $fullPath.Replace('\', '/')
}

function Ensure-Directory {
    param([string]$Path)

    if (-not (Test-Path $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

function Get-PhysicalLineCount {
    param([string]$Path)

    try {
        return @(Get-Content -Path $Path).Count
    }
    catch {
        return 0
    }
}

function Parse-FrontMatter {
    param([string]$RawContent)

    $result = @{}
    if ($RawContent -notmatch '(?s)^---\s*(.*?)\s*---') {
        return $result
    }

    $block = $Matches[1]
    foreach ($line in ($block -split "`r?`n")) {
        if ($line -notmatch '^\s*([a-zA-Z0-9_-]+)\s*:\s*(.+?)\s*$') {
            continue
        }

        $key = $Matches[1].Trim()
        $value = $Matches[2].Trim().Trim('"')
        $result[$key] = $value
    }

    return $result
}

function Get-ProjectPathsConfig {
    param([string]$ResolvedRoot)

    $baseRoot = if ([string]::IsNullOrWhiteSpace($ResolvedRoot)) { (Get-Location).Path } else { $ResolvedRoot }
    $configPath = Join-Path $baseRoot '.mastermind/project-paths.json'
    if (Test-Path $configPath) {
        return (Get-Content -Path $configPath -Raw -Encoding UTF8 | ConvertFrom-Json)
    }

    return [PSCustomObject]@{
        frontend = [PSCustomObject]@{
            repo_root = 'frontend-app'
            source_root = 'frontend-app/src'
            step_definitions_root_template = 'frontend-app/src/{domain}/tests/steps'
        }
        backend = [PSCustomObject]@{
            source_root = 'backend-app'
            specs_root = 'backend-tests'
            features_root = 'backend-tests/Features'
        }
        python = [PSCustomObject]@{
            source_roots = @('python')
            feature_roots = @('python-tests/features')
        }
        code_roots = @('frontend-app/src', 'backend-app', 'backend-tests', 'python')
        feature_roots = @('backend-tests/Features', 'frontend-app/src', 'python-tests/features')
    }
}

function Get-ConfiguredCodeRoots {
    param([string]$ResolvedRoot)

    return @((Get-ProjectPathsConfig -ResolvedRoot $ResolvedRoot).code_roots)
}

function Get-ConfiguredFeatureRoots {
    param([string]$ResolvedRoot)

    return @((Get-ProjectPathsConfig -ResolvedRoot $ResolvedRoot).feature_roots)
}

function Get-ConfiguredFrontendSourceRoot {
    param([string]$ResolvedRoot)

    return [string](Get-ProjectPathsConfig -ResolvedRoot $ResolvedRoot).frontend.source_root
}

function Get-ConfiguredFrontendRepoRoot {
    param([string]$ResolvedRoot)

    return [string](Get-ProjectPathsConfig -ResolvedRoot $ResolvedRoot).frontend.repo_root
}

function Get-ConfiguredBackendSourceRoot {
    param([string]$ResolvedRoot)

    return [string](Get-ProjectPathsConfig -ResolvedRoot $ResolvedRoot).backend.source_root
}

function Get-ConfiguredBackendSpecsRoot {
    param([string]$ResolvedRoot)

    return [string](Get-ProjectPathsConfig -ResolvedRoot $ResolvedRoot).backend.specs_root
}

function Get-ConfiguredPythonSourceRoots {
    param([string]$ResolvedRoot)

    return @((Get-ProjectPathsConfig -ResolvedRoot $ResolvedRoot).python.source_roots)
}

function Get-ConfiguredFrontendStepsRoot {
    param(
        [string]$ResolvedRoot,
        [string]$Domain
    )

    $template = [string](Get-ProjectPathsConfig -ResolvedRoot $ResolvedRoot).frontend.step_definitions_root_template
    return $template.Replace('{domain}', $Domain)
}

function Test-RelativePathStartsWithSegment {
    param(
        [string]$RelativePath,
        [string]$Prefix
    )

    if ([string]::IsNullOrWhiteSpace($RelativePath) -or [string]::IsNullOrWhiteSpace($Prefix)) {
        return $false
    }

    $normalizedPath = $RelativePath.Replace('\', '/').Trim('/')
    $normalizedPrefix = $Prefix.Replace('\', '/').Trim('/')

    return $normalizedPath.Equals($normalizedPrefix, [System.StringComparison]::OrdinalIgnoreCase) -or
        $normalizedPath.StartsWith("$normalizedPrefix/", [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-DomainFromRelativePath {
    param(
        [string]$RelativePath,
        [string]$ResolvedRoot
    )

    if ([string]::IsNullOrWhiteSpace($RelativePath)) {
        return 'unknown'
    }

    $normalized = $RelativePath.Replace('\', '/').Replace('\\', '/')
    $parts = $normalized.Split('/')

    $frontendSourceRoot = Get-ConfiguredFrontendSourceRoot -ResolvedRoot $ResolvedRoot
    $backendSourceRoot = Get-ConfiguredBackendSourceRoot -ResolvedRoot $ResolvedRoot
    $backendSpecsRoot = Get-ConfiguredBackendSpecsRoot -ResolvedRoot $ResolvedRoot

    if (Test-RelativePathStartsWithSegment -RelativePath $normalized -Prefix $frontendSourceRoot) {
        $remainder = $normalized.Substring($frontendSourceRoot.Length).TrimStart('/')
        $frontendParts = @($remainder.Split('/') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if ($frontendParts.Length -ge 1) {
            return $frontendParts[0].ToLowerInvariant()
        }

        return 'frontend'
    }

    if (Test-RelativePathStartsWithSegment -RelativePath $normalized -Prefix $backendSourceRoot) {
        $remainder = $normalized.Substring($backendSourceRoot.Length).TrimStart('/')
        $backendParts = @($remainder.Split('/') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if ($backendParts.Length -ge 1) {
            return $backendParts[0].ToLowerInvariant()
        }

        return 'backend'
    }

    if (Test-RelativePathStartsWithSegment -RelativePath $normalized -Prefix $backendSpecsRoot) {
        return 'backend-tests'
    }

    if ($parts.Length -ge 1) {
        return $parts[0].ToLowerInvariant()
    }

    return 'unknown'
}

function Get-Tokens {
    param([string]$Text)

    $tokens = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $tokens
    }

    $matches = [regex]::Matches($Text.ToLowerInvariant(), '[a-z0-9_\-]{2,}')
    foreach ($match in $matches) {
        $tokens.Add($match.Value)
    }

    return $tokens
}

function Get-FileContentHash {
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path $Path)) {
        return ''
    }

    try {
        return (Get-FileHash -Path $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    catch {
        return ''
    }
}

function Get-StableObjectHash {
    param([AllowNull()][object]$Value)

    if ($null -eq $Value) {
        return ''
    }

    try {
        $json = $Value | ConvertTo-Json -Depth 32 -Compress
        if ([string]::IsNullOrWhiteSpace([string]$json)) {
            return ''
        }

        $sha = [System.Security.Cryptography.SHA256]::Create()
        try {
            $bytes = [System.Text.Encoding]::UTF8.GetBytes([string]$json)
            $hashBytes = $sha.ComputeHash($bytes)
            return ([System.BitConverter]::ToString($hashBytes).Replace('-', '').ToLowerInvariant())
        }
        finally {
            $sha.Dispose()
        }
    }
    catch {
        return ''
    }
}
