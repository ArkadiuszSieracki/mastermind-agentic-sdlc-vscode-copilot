Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Add-FrontendChecks {
    param(
        [System.Collections.Generic.List[object]]$Checks,
        [string]$RepoRoot,
        [string]$FrontendRoot,
        [string[]]$ResolvedPaths,
        [string[]]$NormalizedInputPaths
    )

    $normalizedCount = [int](($NormalizedInputPaths | Measure-Object).Count)
    $resolvedCount = [int](($ResolvedPaths | Measure-Object).Count)

    if ($normalizedCount -gt 0 -and $resolvedCount -eq 0) {
        $Checks.Add((New-CheckResult -Name 'input-path-resolution' -Passed $false -Messages @('No input paths could be resolved.')))
        return
    }

    if ($resolvedCount -eq 0) {
        return
    }

    $frontendResolved = New-Object System.Collections.Generic.List[string]
    foreach ($path in $ResolvedPaths) {
        if ($path.StartsWith($FrontendRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            $frontendResolved.Add($path)
        }
    }

    $sxMessages = New-Object System.Collections.Generic.List[string]
    $styledHtmlMessages = New-Object System.Collections.Generic.List[string]
    $i18nFallbackMessages = New-Object System.Collections.Generic.List[string]

    $styledHtmlRegex = 'styled\.(div|span|p|a|button|input|textarea|select|ul|li|img|section|article|header|footer|main|nav|label|form|h1|h2|h3|h4|h5|h6)`'
    $i18nFallbackRegex = '\bt\(\s*[''\"][^''\"]+[''\"]\s*,\s*[''\"]'

    foreach ($path in $frontendResolved) {
        $relative = $path.Replace($RepoRoot + '\\', '')
        $content = @(Get-Content -Path $path)

        for ($i = 0; $i -lt $content.Count; $i++) {
            $line = $content[$i]
            if ($line -match '\bsx\s*=') {
                $sxMessages.Add("sx usage: ${relative}:$($i + 1)")
            }
            if ([regex]::IsMatch($line, $styledHtmlRegex)) {
                $styledHtmlMessages.Add("styled.html usage: ${relative}:$($i + 1)")
            }
            if ([regex]::IsMatch($line, $i18nFallbackRegex)) {
                $i18nFallbackMessages.Add("i18n fallback string usage: ${relative}:$($i + 1)")
            }
        }
    }

    $Checks.Add((New-CheckResult -Name 'style-guard-no-sx' -Passed ($sxMessages.Count -eq 0) -Messages $sxMessages))
    $Checks.Add((New-CheckResult -Name 'style-guard-no-styled-html-tags' -Passed ($styledHtmlMessages.Count -eq 0) -Messages $styledHtmlMessages))
    $Checks.Add((New-CheckResult -Name 'i18n-guard-no-fallback-strings' -Passed ($i18nFallbackMessages.Count -eq 0) -Messages $i18nFallbackMessages))

    $domainMessages = New-Object System.Collections.Generic.List[string]
    $domains = New-Object System.Collections.Generic.HashSet[string]

    foreach ($path in $frontendResolved) {
        $relative = $path.Replace($RepoRoot + '\\', '').Replace('\\', '/')
        if (-not $relative.StartsWith('martous-front/src/')) { continue }

        $parts = $relative.Split('/')
        if ($parts.Length -lt 3) { continue }

        [void]$domains.Add($parts[2])
    }

    foreach ($domain in $domains) {
        $featureGlob = Join-Path $FrontendRoot "$domain/tests"
        $hasFeatures = $false
        if (Test-Path -Path $featureGlob) {
            $hasFeatures = (@(Get-ChildItem -Path $featureGlob -Recurse -File -Filter '*.feature') | Measure-Object).Count -gt 0
        }

        if (-not $hasFeatures) {
            $domainMessages.Add("Missing feature tests in domain: $domain")
        }
    }

    $Checks.Add((New-CheckResult -Name 'test-target-guard-feature-files' -Passed ($domainMessages.Count -eq 0) -Messages $domainMessages))
}
