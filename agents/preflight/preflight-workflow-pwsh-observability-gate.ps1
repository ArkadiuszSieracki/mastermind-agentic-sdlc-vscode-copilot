[CmdletBinding()]
param(
    [string]$ProjectRoot = '.',
    [switch]$EmitJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$startedAt = Get-Date
$status = 'fail'
$succeeded = $false
$message = 'Observability gate validation failed.'
$failedChecks = New-Object System.Collections.Generic.List[string]

function Test-Pattern {
    param(
        [string]$Text,
        [string]$Pattern
    )

    return [bool]($Text -match $Pattern)
}

try {
    $resolvedProjectRoot = (Resolve-Path -Path $ProjectRoot).Path

    $mainPath = Join-Path $resolvedProjectRoot '.github/agents/invoke-isolated-powershell.ps1'
    $detachedPath = Join-Path $resolvedProjectRoot '.github/agents/invoke-isolated-powershell-detached.ps1'
    $runPreflightRetestPath = Join-Path $resolvedProjectRoot '.github/agents/run-preflight-retest.ps1'

    if (-not (Test-Path -LiteralPath $mainPath)) {
        throw "Missing required file: $mainPath"
    }

    if (-not (Test-Path -LiteralPath $detachedPath)) {
        throw "Missing required file: $detachedPath"
    }

    if (-not (Test-Path -LiteralPath $runPreflightRetestPath)) {
        throw "Missing required file: $runPreflightRetestPath"
    }

    $mainContent = Get-Content -LiteralPath $mainPath -Raw -Encoding UTF8
    $detachedContent = Get-Content -LiteralPath $detachedPath -Raw -Encoding UTF8
    $runPreflightRetestContent = Get-Content -LiteralPath $runPreflightRetestPath -Raw -Encoding UTF8

    $checks = @(
        @{ name = 'main_has_param_NoTelemetryWindow'; passed = (Test-Pattern -Text $mainContent -Pattern '(?ms)\[switch\]\s*\$NoTelemetryWindow\b') },
        @{ name = 'main_has_param_NoWorkerWindow'; passed = (Test-Pattern -Text $mainContent -Pattern '(?ms)\[switch\]\s*\$NoWorkerWindow\b') },
        @{ name = 'main_passes_EnableTelemetryWindow'; passed = (Test-Pattern -Text $mainContent -Pattern '(?ms)-EnableTelemetryWindow\b') },
        @{ name = 'main_passes_EnableWorkerWindow'; passed = (Test-Pattern -Text $mainContent -Pattern '(?ms)-EnableWorkerWindow\b') },
        @{ name = 'detached_has_param_EnableTelemetryWindow'; passed = (Test-Pattern -Text $detachedContent -Pattern '(?ms)\[bool\]\s*\$EnableTelemetryWindow\b') },
        @{ name = 'detached_has_param_EnableWorkerWindow'; passed = (Test-Pattern -Text $detachedContent -Pattern '(?ms)\[bool\]\s*\$EnableWorkerWindow\b') },
        @{ name = 'detached_has_telemetry_window_pid_in_result'; passed = (Test-Pattern -Text $detachedContent -Pattern '(?ms)telemetry_window_pid\s*=') },
        @{ name = 'detached_uses_ClearHost_in_telemetry_script'; passed = (Test-Pattern -Text $detachedContent -Pattern '(?ms)Clear-Host') },
        @{ name = 'detached_has_powershell_exe_fallback'; passed = (Test-Pattern -Text $detachedContent -Pattern '(?ms)Get-Command\s+powershell\b') },
        @{ name = 'detached_worker_adds_NonInteractive'; passed = (Test-Pattern -Text $detachedContent -Pattern '(?ms)\$effectiveArgumentList\s*=\s*@\(\$ArgumentList\).*?''-NonInteractive''') },
        @{ name = 'run_preflight_retest_adds_NonInteractive'; passed = (Test-Pattern -Text $runPreflightRetestContent -Pattern '(?ms)-NonInteractive') }
    )

    foreach ($check in $checks) {
        if (-not [bool]$check.passed) {
            $failedChecks.Add([string]$check.name) | Out-Null
        }
    }

    $checksTotal = @($checks).Count
    $checksPassed = $checksTotal - $failedChecks.Count

    if ($failedChecks.Count -eq 0) {
        $status = 'pass'
        $succeeded = $true
        $message = 'Observability gate passed.'
    }
    else {
        $status = 'fail'
        $succeeded = $false
        $message = "Observability gate failed. Failed checks: $($failedChecks.Count)"
    }
}
catch {
    $status = 'fail'
    $succeeded = $false
    $message = 'Observability gate crashed during validation.'
    $failedChecks.Add('runtime_error') | Out-Null
}
finally {
    $durationMs = [int][Math]::Round(((Get-Date) - $startedAt).TotalMilliseconds)

    $checksTotalFinal = if ($null -ne $checksTotal) { [int]$checksTotal } else { 0 }
    $checksPassedFinal = if ($null -ne $checksPassed) { [int]$checksPassed } else { 0 }

    $summary = [PSCustomObject][ordered]@{
        status = $status
        succeeded = $succeeded
        message = $message
        checks_passed = $checksPassedFinal
        checks_total = $checksTotalFinal
        failed_checks = @($failedChecks)
        duration_ms = $durationMs
    }

    if ($EmitJson) {
        $summary | ConvertTo-Json -Depth 8 | Write-Output
    }
    else {
        $summary | ConvertTo-Json -Depth 8 | Write-Output
    }

    exit 0
}
