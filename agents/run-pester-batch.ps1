#Requires -Version 5.1
<#
.SYNOPSIS
Template/wrapper for running Pester tests via PowerShell executor without generating ScriptBlock each time.

.PARAMETER TestFiles
Array of relative paths to test files in .github/agents/tests/

.PARAMETER ProjectRoot
Root of the project. Defaults to parent of PSScriptRoot's parent.

.PARAMETER OutputRoot
Output root for artifacts. Defaults to .mastermind

.PARAMETER RunViaExecutor
If true, execute via invoke-isolated-powershell.ps1 (detached mode).
If false, execute directly inline.

.EXAMPLE
& .github/agents/run-pester-batch.ps1 -TestFiles @(
    'workflow-preflight.Tests.ps1',
    'workflow-metrics-finalize.Tests.ps1'
) -RunViaExecutor
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string[]]$TestFiles,

    [string]$ProjectRoot = (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent),

    [string]$OutputRoot = '.mastermind',

    [switch]$RunViaExecutor
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Load artifact paths utility
. (Join-Path $PSScriptRoot 'get-artifact-paths.ps1')

# ============================================================================
# Pester batch runner function - encapsulates test execution logic
# ============================================================================

function Invoke-PesterBatch {
    param(
        [string[]]$TestFilePaths,
        [string]$TestBasePath,
        [string]$ResolvedProjectRoot
    )

    $startedAt = Get-Date
    $summary = [ordered]@{
        status           = 'fail'
        succeeded        = $false
        message          = 'Pester batch execution failed.'
        error_type       = ''
        error_message    = ''
        duration_ms      = 0
        tests_passed     = 0
        tests_failed     = 0
        failed_files     = @()
    }

    try {
        Set-StrictMode -Version Latest
        Import-Module Pester -Force -ErrorAction Stop

        $allResults = @()
        $totalPassed = 0
        $totalFailed = 0
        $failedTestFiles = @()

        foreach ($testFile in $TestFilePaths) {
            $fullTestPath = Join-Path $TestBasePath $testFile

            if (-not (Test-Path $fullTestPath)) {
                $summary.error_message += "Test file not found: $fullTestPath; "
                $failedTestFiles += $testFile
                $totalFailed++
                continue
            }

            # Run Pester without error termination on test failures
            $pesterResult = Invoke-Pester -Path $fullTestPath -Output Detailed -PassThru -ErrorAction Continue

            if ($null -ne $pesterResult) {
                $allResults += $pesterResult

                # Extract pass/fail counts safely with strict mode
                $passCount = if ($null -ne $pesterResult.PSObject.Properties['PassedCount']) {
                    [int]$pesterResult.PassedCount
                } else {
                    0
                }

                $failCount = if ($null -ne $pesterResult.PSObject.Properties['FailedCount']) {
                    [int]$pesterResult.FailedCount
                } else {
                    0
                }

                $totalPassed += $passCount
                $totalFailed += $failCount

                if ($failCount -gt 0) {
                    $failedTestFiles += $testFile
                }
            }
        }

        # Build final summary
        $summary.tests_passed = $totalPassed
        $summary.tests_failed = $totalFailed
        $summary.failed_files = @($failedTestFiles)

        if ($totalFailed -gt 0) {
            $summary.status = 'fail'
            $summary.succeeded = $false
            $summary.message = "Failed tests: $($failedTestFiles -join '; '). Passed: $totalPassed, Failed: $totalFailed"
        } else {
            $summary.status = 'pass'
            $summary.succeeded = $true
            $summary.message = "All tests passed. Total: $totalPassed"
        }
    }
    catch {
        $summary.status = 'fail'
        $summary.succeeded = $false
        $summary.error_type = $_.Exception.GetType().FullName
        $summary.error_message = $_.Exception.Message
        $summary.message = "Pester batch execution crashed: $($_.Exception.Message)"
    }
    finally {
        $summary.duration_ms = [int][Math]::Round(((Get-Date) - $startedAt).TotalMilliseconds)
    }

    return $summary
}

# ============================================================================
# Main execution logic
# ============================================================================

$testBasePath = Join-Path $ProjectRoot '.github/agents/tests'

if ($RunViaExecutor) {
    # ========================================================================
    # Mode 1: Execute via invoke-isolated-powershell.ps1 (executor wrapper)
    # ========================================================================

    # Build the ScriptBlock text that will be passed to the executor
    $scriptBlockText = @'
    $startedAt = Get-Date
    $summary = [ordered]@{
        status           = 'fail'
        succeeded        = $false
        message          = 'Pester batch execution failed.'
        error_type       = ''
        error_message    = ''
        duration_ms      = 0
        tests_passed     = 0
        tests_failed     = 0
        failed_files     = @()
    }

    try {
        Set-StrictMode -Version Latest
        Import-Module Pester -Force -ErrorAction Stop

        # Deserialize test files from payload (will be injected by executor)
        $testFiles = @($global:PESTER_TEST_FILES)
        $testBasePath = [string]$global:PESTER_TEST_BASE_PATH
        $projectRoot = [string]$global:PESTER_PROJECT_ROOT

        $totalPassed = 0
        $totalFailed = 0
        $failedTestFiles = @()

        foreach ($testFile in $testFiles) {
            $fullTestPath = Join-Path $testBasePath $testFile

            if (-not (Test-Path $fullTestPath)) {
                $summary.error_message += "Test file not found: $fullTestPath; "
                $failedTestFiles += $testFile
                $totalFailed++
                continue
            }

            # Run Pester without error termination on test failures
            $pesterResult = Invoke-Pester -Path $fullTestPath -Output Detailed -PassThru -ErrorAction Continue

            if ($null -ne $pesterResult) {
                # Extract pass/fail counts safely with strict mode
                $passCount = if ($null -ne $pesterResult.PSObject.Properties['PassedCount']) {
                    [int]$pesterResult.PassedCount
                } else {
                    0
                }

                $failCount = if ($null -ne $pesterResult.PSObject.Properties['FailedCount']) {
                    [int]$pesterResult.FailedCount
                } else {
                    0
                }

                $totalPassed += $passCount
                $totalFailed += $failCount

                if ($failCount -gt 0) {
                    $failedTestFiles += $testFile
                }
            }
        }

        # Build final summary
        $summary.tests_passed = $totalPassed
        $summary.tests_failed = $totalFailed
        $summary.failed_files = [string[]]@($failedTestFiles)

        if ($totalFailed -gt 0) {
            $summary.status = 'fail'
            $summary.succeeded = $false
            $summary.message = "Failed tests: $($failedTestFiles -join '; '). Passed: $totalPassed, Failed: $totalFailed"
        } else {
            $summary.status = 'pass'
            $summary.succeeded = $true
            $summary.message = "All tests passed. Total: $totalPassed"
        }
    }
    catch {
        $summary.status = 'fail'
        $summary.succeeded = $false
        $summary.error_type = $_.Exception.GetType().FullName
        $summary.error_message = $_.Exception.Message
        $summary.message = "Pester batch execution crashed: $($_.Exception.Message)"
    }
    finally {
        $summary.duration_ms = [int][Math]::Round(((Get-Date) - $startedAt).TotalMilliseconds)
        $summaryObj = [PSCustomObject]$summary
        $summaryObj | ConvertTo-Json -Depth 6 | Write-Output
    }
'@

    # Get artifact paths for result/log outputs
    $artifactPaths = Get-ArtifactPaths -ProjectRoot $ProjectRoot -OutputRoot $OutputRoot
    $resultPath = Join-Path $ProjectRoot '.mastermind\tmp-pester-batch-result.json'
    $logPath = Join-Path $ProjectRoot '.mastermind\tmp-pester-batch.log'

    # Prepare payload with test parameters
    $payload = @{
        PESTER_TEST_FILES       = @($TestFiles)
        PESTER_TEST_BASE_PATH   = $testBasePath
        PESTER_PROJECT_ROOT     = $ProjectRoot
    }

    $payloadPath = Join-Path $ProjectRoot '.mastermind\tmp-pester-batch-payload.json'
    $payload | ConvertTo-Json -Depth 6 | Set-Content -Path $payloadPath -Encoding utf8

    # Run preflight validation
    $preflightPath = Join-Path $PSScriptRoot 'preflight-powershell-instruction.ps1'
    $preflightResult = & $preflightPath -InstructionText $scriptBlockText -EmitJson -NoFailOnIssues
    $preflightJson = $preflightResult | ConvertFrom-Json -ErrorAction SilentlyContinue

    if ($null -ne $preflightJson -and -not $preflightJson.succeeded) {
        Write-Error "Preflight validation failed: $($preflightJson.message)"
        exit 1
    }

    # Execute via runner
    $runnerPath = Join-Path $PSScriptRoot 'invoke-isolated-powershell.ps1'
    $runnerResult = & $runnerPath `
        -Mode detached `
        -ScriptBlockText $scriptBlockText `
        -PayloadPath $payloadPath `
        -ResultPath $resultPath `
        -LogPath $logPath `
        -EmitJson

    if ($runnerResult) {
        $runnerResult | ConvertTo-Json -Depth 6
    }
}
else {
    # ========================================================================
    # Mode 2: Execute directly (inline)
    # ========================================================================

    $result = Invoke-PesterBatch -TestFilePaths $TestFiles -TestBasePath $testBasePath -ResolvedProjectRoot $ProjectRoot

    $result | ConvertTo-Json -Depth 6
}
