Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function New-CheckResult {
    param(
        [string]$Name,
        [bool]$Passed,
        [string[]]$Messages = @()
    )

    return [PSCustomObject]@{
        name = $Name
        passed = $Passed
        messages = @($Messages)
    }
}

function Normalize-Path {
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return $null
    }

    try {
        $resolved = Resolve-Path -Path $Path -ErrorAction Stop
        return $resolved.Path
    }
    catch {
        try {
            $repoRelative = Join-Path (Resolve-Path '.').Path $Path
            $resolvedRepoRelative = Resolve-Path -Path $repoRelative -ErrorAction Stop
            return $resolvedRepoRelative.Path
        }
        catch {
            return $null
        }
    }
}

function Normalize-InputPaths {
    param([string[]]$Paths)

    $normalizedInputPaths = New-Object System.Collections.Generic.List[string]
    foreach ($path in $Paths) {
        if ($path -match ',') {
            foreach ($part in $path.Split(',')) {
                $trimmed = $part.Trim().Trim('"').Trim("'")
                if (-not [string]::IsNullOrWhiteSpace($trimmed)) {
                    $normalizedInputPaths.Add($trimmed)
                }
            }
            continue
        }

        $trimmedSingle = $path.Trim().Trim('"').Trim("'")
        if (-not [string]::IsNullOrWhiteSpace($trimmedSingle)) {
            $normalizedInputPaths.Add($trimmedSingle)
        }
    }

    return @($normalizedInputPaths)
}

function Resolve-InputPaths {
    param([string[]]$Paths)

    $resolvedPaths = New-Object System.Collections.Generic.List[string]
    foreach ($path in $Paths) {
        $normalized = Normalize-Path -Path $path
        if ($null -ne $normalized) {
            $resolvedPaths.Add($normalized)
        }
    }

    return @($resolvedPaths)
}
