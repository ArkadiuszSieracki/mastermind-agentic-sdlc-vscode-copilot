Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Add-RepositoryFileSizeChecks {
    param(
        [System.Collections.Generic.List[object]]$Checks,
        [string]$RepoRoot,
        [string[]]$ResolvedPaths
    )

    if ([int](($ResolvedPaths | Measure-Object).Count) -eq 0) {
        return
    }

    $oversizedMessages = New-Object System.Collections.Generic.List[string]
    $guardedExtensions = @('.ps1', '.cmd', '.sh', '.py', '.cs', '.ts', '.tsx', '.js', '.jsx', '.feature')

    foreach ($path in $ResolvedPaths) {
        # Kompatybilne z PS 5.1 - GetRelativePath jest dostępny dopiero w PS 7+
        $repoRootNormalized = $RepoRoot.Replace('\', '/').TrimEnd('/')
        $pathNormalized = $path.Replace('\', '/').TrimEnd('/')
        
        if ($pathNormalized.StartsWith($repoRootNormalized + '/')) {
            $relative = $pathNormalized.Substring($repoRootNormalized.Length + 1)
        } else {
            $relative = $pathNormalized
        }
        
        if ($relative.StartsWith('./')) {
            $relative = $relative.Substring(2)
        }

        if ($relative.StartsWith('../', [System.StringComparison]::Ordinal) -or $relative -eq '..') {
            continue
        }

        $isGuardedPath =
            $relative.StartsWith('.github/agents/', [System.StringComparison]::OrdinalIgnoreCase) -or
            $relative.StartsWith('scripts/', [System.StringComparison]::OrdinalIgnoreCase) -or
            $relative.StartsWith('martous-front/src/', [System.StringComparison]::OrdinalIgnoreCase) -or
            $relative.StartsWith('martous-front/scripts/', [System.StringComparison]::OrdinalIgnoreCase) -or
            $relative.StartsWith('Martous/', [System.StringComparison]::OrdinalIgnoreCase) -or
            $relative.StartsWith('Martous.Specs/', [System.StringComparison]::OrdinalIgnoreCase) -or
            $relative.StartsWith('Tests/', [System.StringComparison]::OrdinalIgnoreCase) -or
            $relative.StartsWith('Wave2Vec/', [System.StringComparison]::OrdinalIgnoreCase) -or
            $relative.StartsWith('python-tests/', [System.StringComparison]::OrdinalIgnoreCase) -or
            $relative.StartsWith('parser/', [System.StringComparison]::OrdinalIgnoreCase) -or
            $relative.StartsWith('llm-correction/', [System.StringComparison]::OrdinalIgnoreCase)

        if (-not $isGuardedPath) {
            continue
        }

        $extension = [System.IO.Path]::GetExtension($path)
        if ($guardedExtensions -notcontains $extension.ToLowerInvariant()) {
            continue
        }

        $lineCount = @(Get-Content -Path $path).Count
        if ($lineCount -gt 200) {
            $oversizedMessages.Add("File over 200 lines: $relative ($lineCount)")
        }
    }

    $Checks.Add((New-CheckResult -Name 'file-size-under-200-lines' -Passed ($oversizedMessages.Count -eq 0) -Messages $oversizedMessages))
}