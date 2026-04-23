#Requires -Version 5.1
Set-StrictMode -Version Latest
<#
.SYNOPSIS
Returns resolved artifact paths for MastermindHome workflow outputs.
Reads from .mastermind/config/artifact-paths.json; respects $env:MASTERMIND_OUTPUT_ROOT override.

.OUTPUTS
Hashtable: artifact key -> absolute path
#>
function Get-ArtifactPaths {
    param(
        [string]$ProjectRoot = '.',
        [string]$OutputRoot  = ''
    )

    $configPath = Join-Path $ProjectRoot '.mastermind/config/artifact-paths.json'
    if (-not (Test-Path $configPath)) {
        throw "artifact-paths.json not found at: $configPath"
    }

    $config = Get-Content $configPath -Raw | ConvertFrom-Json

    # Priority: explicit param > env var > JSON config
    $root = if ($OutputRoot) {
        $OutputRoot
    } elseif ($env:MASTERMIND_OUTPUT_ROOT) {
        $env:MASTERMIND_OUTPUT_ROOT
    } else {
        Join-Path $ProjectRoot $config.output_root
    }

    # Security: ensure root stays inside ProjectRoot (prevent path traversal)
    $resolvedRoot    = [System.IO.Path]::GetFullPath($root)
    $resolvedProject = [System.IO.Path]::GetFullPath($ProjectRoot)
    if (-not $resolvedRoot.StartsWith($resolvedProject, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "OutputRoot '$root' escapes ProjectRoot '$ProjectRoot'. Aborting."
    }

    $paths = @{}
    foreach ($prop in $config.artifacts.PSObject.Properties) {
        $paths[$prop.Name] = Join-Path $resolvedRoot $prop.Value
    }
    return $paths
}
