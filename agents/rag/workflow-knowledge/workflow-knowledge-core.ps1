Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Convert-PercentStringToNumber {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) { return 0.0 }
    $clean = $Value.Trim().Replace('%', '')
    $number = 0.0
    if ([double]::TryParse($clean, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$number)) {
        return $number
    }

    return 0.0
}

function Get-ChangedFilesForDate {
    param(
        [string]$ResolvedRoot,
        [string]$Date,
        [string]$Domain
    )

    if ([string]::IsNullOrWhiteSpace($Date)) { return @() }

    $from = $null
    try {
        $from = [DateTime]::Parse($Date, [System.Globalization.CultureInfo]::InvariantCulture)
    }
    catch {
        return @()
    }

    $to = $from.AddDays(1)
    $files = @()

    Push-Location $ResolvedRoot
    try {
        $raw = @(git log --since "$($from.ToString('yyyy-MM-dd')) 00:00:00" --until "$($to.ToString('yyyy-MM-dd')) 00:00:00" --name-only --pretty=format: 2>$null)
        $files = @($raw | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.Trim().Replace('\\', '/') } | Select-Object -Unique)
    }
    catch {
        return @()
    }
    finally {
        Pop-Location
    }

    if ([string]::IsNullOrWhiteSpace($Domain)) {
        return @($files | Select-Object -First 30)
    }

    $frontendSourceRoot = Get-ConfiguredFrontendSourceRoot -ResolvedRoot $ResolvedRoot
    $backendSourceRoot = Get-ConfiguredBackendSourceRoot -ResolvedRoot $ResolvedRoot
    $backendSpecsRoot = Get-ConfiguredBackendSpecsRoot -ResolvedRoot $ResolvedRoot
    $pythonRoots = @(Get-ConfiguredPythonSourceRoots -ResolvedRoot $ResolvedRoot)

    $domainFiltered = @()
    foreach ($file in $files) {
        $matchesPythonRoot = @($pythonRoots | Where-Object { $file.StartsWith("$_/", [System.StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
        if ($file.StartsWith("$frontendSourceRoot/$Domain/", [System.StringComparison]::OrdinalIgnoreCase) -or
            $file.StartsWith("$backendSourceRoot/", [System.StringComparison]::OrdinalIgnoreCase) -or
            $file.StartsWith("$backendSpecsRoot/", [System.StringComparison]::OrdinalIgnoreCase) -or
            $matchesPythonRoot -or
            $file.StartsWith('.github/', [System.StringComparison]::OrdinalIgnoreCase)) {
            $domainFiltered += $file
        }
    }

    $selected = if ($domainFiltered.Count -gt 0) { $domainFiltered } else { $files }
    return @($selected | Select-Object -First 30)
}

function Get-OwnershipProfile {
    param([string]$Domain)

    $d = if ([string]::IsNullOrWhiteSpace($Domain)) { 'general' } else { $Domain.ToLowerInvariant() }
    switch ($d) {
        'wizard' {
            return [PSCustomObject]@{
                agents = @('Domain Implementer', 'Code Reviewer', 'Test Finisher')
                skills = @('component-purity', 'ui-test-patterns', 'workflow-ui-ux-gate')
            }
        }
        'training' {
            return [PSCustomObject]@{
                agents = @('Domain Implementer', 'Code Reviewer', 'QA')
                skills = @('split-refactor-quality', 'ddd-quality-check', 'workflow-security-gate')
            }
        }
        'workflow' {
            return [PSCustomObject]@{
                agents = @('Domain Orchestrator', 'Scope Mapper', 'Test Finisher')
                skills = @('workflow-task-simplification', 'workflow-optimizer', 'workflow-metrics-telemetry', 'workflow-context-guard')
            }
        }
        'backend' {
            return [PSCustomObject]@{
                agents = @('Domain Implementer', 'Code Reviewer', 'Test Finisher')
                skills = @('ddd-quality-check', 'ef-core-db-review', 'db-optimization', 'workflow-security-gate')
            }
        }
        'frontend' {
            return [PSCustomObject]@{
                agents = @('Expert React Frontend Engineer', 'Domain Implementer', 'Code Reviewer')
                skills = @('component-purity', 'react-performance', 'workflow-ui-ux-gate', 'ui-test-patterns')
            }
        }
        default {
            return [PSCustomObject]@{
                agents = @('Domain Orchestrator', 'Domain Implementer')
                skills = @('workflow-task-simplification', 'split-refactor-quality')
            }
        }
    }
}
