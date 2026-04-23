param(
    [string]$ProjectRoot = '.',
    [string]$RulesPath = '.mastermind/agents/subtree-sanity-rules.json',
    [switch]$EmitJson,
    [switch]$FailOnIssues = $true
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$startedAt = Get-Date
$summary = [ordered]@{
    status = 'fail'
    succeeded = $false
    message = 'Subtree sanity gate failed.'
    error_type = ''
    error_message = ''
    duration_ms = 0
    project_root = ''
    rules_path = ''
    counts = [ordered]@{
        scanned_files = 0
        runtime_blockers = 0
        project_specific_hits = 0
    }
    runtime_blockers = @()
    project_specific_hits = @()
}

function To-RepoRelativePath {
    param(
        [string]$Root,
        [string]$Path
    )

    $rootNormalized = $Root.TrimEnd('\\')
    if ($Path.StartsWith($rootNormalized, [System.StringComparison]::OrdinalIgnoreCase)) {
        $relative = $Path.Substring($rootNormalized.Length).TrimStart('\\')
    }
    else {
        $relative = $Path
    }

    return ($relative -replace '\\', '/')
}

function Resolve-AbsolutePath {
    param(
        [string]$BasePath,
        [string]$TargetPath
    )

    if ([System.IO.Path]::IsPathRooted($TargetPath)) {
        return [string](Resolve-Path -LiteralPath $TargetPath)
    }

    return [string](Resolve-Path -LiteralPath (Join-Path -Path $BasePath -ChildPath $TargetPath))
}

try {
    $resolvedRoot = [string](Resolve-Path -LiteralPath $ProjectRoot)
    $resolvedRulesPath = Resolve-AbsolutePath -BasePath $resolvedRoot -TargetPath $RulesPath
    $githubRoot = Join-Path $resolvedRoot '.github'

    if (-not (Test-Path -LiteralPath $githubRoot)) {
        throw '.github directory not found.'
    }

    $rulesRaw = Get-Content -LiteralPath $resolvedRulesPath -Raw -Encoding UTF8
    $rules = $rulesRaw | ConvertFrom-Json

    $summary.project_root = $resolvedRoot
    $summary.rules_path = $resolvedRulesPath

    $runtimeBlockPatterns = @($rules.runtime_block_patterns)
    $projectMarkers = @($rules.project_markers)
    $projectIncludeExt = @($rules.project_scan_include_extensions)
    $projectExcludePaths = @($rules.project_scan_exclude_paths)

    $runtimeBlockers = New-Object System.Collections.Generic.List[object]
    $projectHits = New-Object System.Collections.Generic.List[object]

    $files = @(Get-ChildItem -LiteralPath $githubRoot -Recurse -File)
    $summary.counts.scanned_files = $files.Count

    foreach ($file in $files) {
        $relativePath = To-RepoRelativePath -Root $resolvedRoot -Path $file.FullName

        foreach ($pattern in $runtimeBlockPatterns) {
            if ($relativePath -match [string]$pattern) {
                $runtimeBlockers.Add([PSCustomObject]@{
                        path = $relativePath
                        reason = 'runtime-artifact-in-github'
                        pattern = [string]$pattern
                    }) | Out-Null
                break
            }
        }

        $skipProjectScan = $false
        foreach ($excludePattern in $projectExcludePaths) {
            if ($relativePath -match [string]$excludePattern) {
                $skipProjectScan = $true
                break
            }
        }

        if ($skipProjectScan) {
            continue
        }

        $extension = [System.IO.Path]::GetExtension($file.Name).ToLowerInvariant()
        if ($extension -notin $projectIncludeExt) {
            continue
        }

        $content = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
        foreach ($marker in $projectMarkers) {
            if ($content -match [regex]::Escape([string]$marker)) {
                $projectHits.Add([PSCustomObject]@{
                        path = $relativePath
                        marker = [string]$marker
                        reason = 'project-specific-content-in-github'
                    }) | Out-Null
            }
        }
    }

    $summary.runtime_blockers = @($runtimeBlockers | Sort-Object path -Unique)
    $summary.project_specific_hits = @($projectHits | Sort-Object path, marker -Unique)
    $summary.counts.runtime_blockers = $summary.runtime_blockers.Count
    $summary.counts.project_specific_hits = $summary.project_specific_hits.Count

    if ($summary.counts.runtime_blockers -eq 0 -and $summary.counts.project_specific_hits -eq 0) {
        $summary.status = 'pass'
        $summary.succeeded = $true
        $summary.message = 'Subtree sanity gate passed. .github is clean for subtree publish.'
    }
    else {
        $summary.status = 'fail'
        $summary.succeeded = $false
        $summary.message = 'Subtree sanity gate found runtime artifacts or project-specific content in .github.'
    }
}
catch {
    $summary.status = 'fail'
    $summary.succeeded = $false
    $summary.message = 'Subtree sanity gate crashed.'
    $summary.error_type = $_.Exception.GetType().FullName
    $summary.error_message = $_.Exception.Message
}
finally {
    $summary.duration_ms = [int][Math]::Round(((Get-Date) - $startedAt).TotalMilliseconds)
    $summaryObject = [PSCustomObject]$summary

    if ($EmitJson) {
        $summaryObject | ConvertTo-Json -Depth 10 | Write-Output
    }
    else {
        $summaryObject | ConvertTo-Json -Depth 10 | Write-Output
    }

    if ($FailOnIssues -and -not $summaryObject.succeeded) {
        exit 1
    }
}
