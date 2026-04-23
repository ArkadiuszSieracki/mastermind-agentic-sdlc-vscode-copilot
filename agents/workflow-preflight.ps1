param(
    [string[]]$Paths = @(),
    [switch]$EmitJson,
    [switch]$NoFailOnIssues
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRootForSource = Split-Path -Parent (Split-Path -Parent $scriptDir)
$preflightModulesDir = Join-Path $repoRootForSource '.github/agents/workflow-preflight'
. (Join-Path $preflightModulesDir 'preflight-common.ps1')
. (Join-Path $preflightModulesDir 'preflight-bdd.ps1')
. (Join-Path $preflightModulesDir 'preflight-frontend.ps1')
. (Join-Path $preflightModulesDir 'preflight-file-size.ps1')
. (Join-Path $preflightModulesDir 'preflight-fsm.ps1')
. (Join-Path $preflightModulesDir 'preflight-tech.ps1')

$checks = New-Object System.Collections.Generic.List[object]
$repoRoot = (Resolve-Path '.').Path
$frontendRoot = Join-Path $repoRoot 'martous-front/src'

Add-BddChecks -Checks $checks -RepoRoot $repoRoot -FrontendRoot $frontendRoot

$normalizedInputPaths = Normalize-InputPaths -Paths $Paths
$resolvedPaths = Resolve-InputPaths -Paths $normalizedInputPaths
Add-FrontendChecks -Checks $checks -RepoRoot $repoRoot -FrontendRoot $frontendRoot -ResolvedPaths $resolvedPaths -NormalizedInputPaths $normalizedInputPaths
Add-RepositoryFileSizeChecks -Checks $checks -RepoRoot $repoRoot -ResolvedPaths $resolvedPaths
Add-FsmChecks -Checks $checks -RepoRoot $repoRoot
Add-TechnologyChecks -Checks $checks -RepoRoot $repoRoot -ResolvedPaths $resolvedPaths

$totalChecks = ($checks | Measure-Object).Count
$passedChecks = ($checks | Where-Object { $_.passed } | Measure-Object).Count
$failedChecks = $totalChecks - $passedChecks

$result = [PSCustomObject]@{
    total_checks = $totalChecks
    passed_checks = $passedChecks
    failed_checks = $failedChecks
    checks = $checks
}

if ($EmitJson) {
    $result | ConvertTo-Json -Depth 6
}
else {
    Write-Output "Preflight checks: $passedChecks/$totalChecks passed"
    foreach ($check in $checks) {
        $status = if ($check.passed) { 'PASS' } else { 'FAIL' }
        Write-Output "[$status] $($check.name)"
        foreach ($message in $check.messages) {
            Write-Output "  - $message"
        }
    }
}

if ($failedChecks -gt 0 -and -not $NoFailOnIssues) {
    exit 1
}

exit 0
