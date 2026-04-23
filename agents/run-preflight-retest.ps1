param(
    [ValidateSet('detached', 'direct', 'worker')]
    [string]$Mode = 'detached',
    [string]$LogPath = '',
    [string]$ResultPath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:TestFiles = @(
    '.github/agents/tests/preflight-powershell-instruction.Tests.ps1'
    '.github/agents/tests/workflow-preflight.Tests.ps1'
    '.github/agents/tests/workflow-preflight-powershell-contract.Tests.ps1'
    '.github/agents/tests/workflow-preflight-tech-routing.Tests.ps1'
    '.github/agents/tests/workflow-preflight-file-size.Tests.ps1'
    '.github/agents/tests/validate-script-anchoring.Tests.ps1'
    '.github/agents/tests/run-preflight-retest.Tests.ps1'
)

function New-BaseSummary {
    param(
        [string]$CurrentMode,
        [string]$DefaultMessage
    )

    return [ordered]@{
        status = 'fail'
        succeeded = $false
        message = $DefaultMessage
        error_type = ''
        error_message = ''
        duration_ms = 0
        mode = $CurrentMode
        run_status = 'not_started'
        pester_version = ''
        test_files = @($script:TestFiles)
        file_results = @()
        worker_exit_code = $null
        log_path = ''
        result_path = ''
        worker_result = $null
    }
}

function Resolve-RepoRoot {
    $repoRootPath = Join-Path -Path $PSScriptRoot -ChildPath '..\..'
    return [string](Resolve-Path -LiteralPath $repoRootPath)
}

function New-DiagnosticsPaths {
    param(
        [string]$RepoRoot,
        [string]$RequestedLogPath,
        [string]$RequestedResultPath
    )

    $diagnosticsDir = Join-Path -Path $RepoRoot -ChildPath '.github/agents/diagnostics'
    if (-not (Test-Path -LiteralPath $diagnosticsDir)) {
        New-Item -Path $diagnosticsDir -ItemType Directory -Force | Out-Null
    }

    $timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
    $resolvedLogPath = if ([string]::IsNullOrWhiteSpace($RequestedLogPath)) {
        Join-Path -Path $diagnosticsDir -ChildPath ("run-preflight-retest-$timestamp.log")
    }
    else {
        $RequestedLogPath
    }

    $resolvedResultPath = if ([string]::IsNullOrWhiteSpace($RequestedResultPath)) {
        Join-Path -Path $diagnosticsDir -ChildPath ("run-preflight-retest-$timestamp.json")
    }
    else {
        $RequestedResultPath
    }

    return [PSCustomObject]@{
        log_path = $resolvedLogPath
        result_path = $resolvedResultPath
    }
}

function Invoke-WorkerRun {
    param(
        [string]$WorkerLogPath,
        [string]$WorkerResultPath
    )

    $workerStartedAt = Get-Date
    $workerSummary = New-BaseSummary -CurrentMode 'worker' -DefaultMessage 'Preflight retest failed.'
    $workerSummary.log_path = $WorkerLogPath
    $workerSummary.result_path = $WorkerResultPath
    $transcriptStarted = $false
    $repoRoot = Resolve-RepoRoot

    try {
        $workerLogDir = Split-Path -Path $WorkerLogPath -Parent
        if (-not [string]::IsNullOrWhiteSpace($workerLogDir) -and -not (Test-Path -LiteralPath $workerLogDir)) {
            New-Item -Path $workerLogDir -ItemType Directory -Force | Out-Null
        }

        $workerResultDir = Split-Path -Path $WorkerResultPath -Parent
        if (-not [string]::IsNullOrWhiteSpace($workerResultDir) -and -not (Test-Path -LiteralPath $workerResultDir)) {
            New-Item -Path $workerResultDir -ItemType Directory -Force | Out-Null
        }

        Start-Transcript -Path $WorkerLogPath -Force | Out-Null
        $transcriptStarted = $true

        Push-Location -LiteralPath $repoRoot
        try {
            $pesterModule = Get-Module -ListAvailable Pester |
                Sort-Object Version -Descending |
                Select-Object -First 1

            $invokePesterCommand = Get-Command Invoke-Pester -ErrorAction SilentlyContinue
            if ($null -eq $invokePesterCommand -and $null -ne $pesterModule) {
                try {
                    Import-Module $pesterModule.ModuleBase -Force -ErrorAction Stop
                }
                catch {
                }

                $invokePesterCommand = Get-Command Invoke-Pester -ErrorAction SilentlyContinue
            }

            if ($null -eq $invokePesterCommand) {
                throw 'Invoke-Pester command is not available.'
            }

            $workerSummary.pester_version = 'unknown'
            if ($null -ne $invokePesterCommand.Module -and $null -ne $invokePesterCommand.Module.Version) {
                $workerSummary.pester_version = $invokePesterCommand.Module.Version.ToString()
            }

            $invokePesterParameterNames = @()
            if ($null -ne $invokePesterCommand.Parameters) {
                $invokePesterParameterNames = @($invokePesterCommand.Parameters.Keys)
            }

            $usePester5Configuration = $invokePesterParameterNames -contains 'Configuration'
            $usePester4PathShow = ($invokePesterParameterNames -contains 'Path') -and ($invokePesterParameterNames -contains 'Show')

            $allPassed = $true
            $fileResults = @()

            foreach ($testFile in $workerSummary.test_files) {
                if (-not (Test-Path -LiteralPath $testFile)) {
                    throw "Required test file was not found: $testFile"
                }

                $fileSucceeded = $false

                if ($usePester5Configuration) {
                    $config = [PesterConfiguration]::Default
                    $config.Run.Path = @($testFile)
                    $config.Run.PassThru = $true
                    $result = Invoke-Pester -Configuration $config

                    $failedCount = 0
                    if ($null -ne $result -and $null -ne $result.FailedCount) {
                        $failedCount = [int]$result.FailedCount
                    }

                    $fileSucceeded = ($failedCount -eq 0)
                }
                elseif ($usePester4PathShow) {
                    $result = Invoke-Pester -Path $testFile -Show All -PassThru

                    $failedCount = 0
                    if ($null -ne $result -and $null -ne $result.FailedCount) {
                        $failedCount = [int]$result.FailedCount
                    }

                    $fileSucceeded = ($failedCount -eq 0)
                }
                else {
                    Invoke-Pester $testFile
                    $fileSucceeded = [bool]$?
                }

                if (-not $fileSucceeded) {
                    $allPassed = $false
                }

                $fileResults += [PSCustomObject]@{
                    test_file = $testFile
                    status = if ($fileSucceeded) { 'passed' } else { 'failed' }
                }
            }

            $workerSummary.file_results = $fileResults
            $workerSummary.run_status = if ($allPassed) { 'passed' } else { 'failed' }
            $workerSummary.succeeded = $allPassed
            $workerSummary.status = if ($allPassed) { 'pass' } else { 'fail' }
            $workerSummary.message = if ($allPassed) {
                'Preflight retest completed successfully.'
            }
            else {
                'Preflight retest completed with test failures.'
            }
        }
        finally {
            Pop-Location
        }
    }
    catch {
        $workerSummary.error_type = $_.Exception.GetType().FullName
        $workerSummary.error_message = $_.Exception.Message
        $workerSummary.run_status = 'error'
    }
    finally {
        if ($transcriptStarted) {
            try {
                Stop-Transcript | Out-Null
            }
            catch {
            }
        }

        $workerSummary.duration_ms = [int][Math]::Round(((Get-Date) - $workerStartedAt).TotalMilliseconds)
        [PSCustomObject]$workerSummary | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $WorkerResultPath -Encoding ascii
    }

    return [PSCustomObject]$workerSummary
}

$startedAt = Get-Date
$summary = New-BaseSummary -CurrentMode $Mode -DefaultMessage 'Preflight retest failed.'
$scriptExitCode = 0

try {
    $repoRoot = Resolve-RepoRoot
    $paths = New-DiagnosticsPaths -RepoRoot $repoRoot -RequestedLogPath $LogPath -RequestedResultPath $ResultPath

    if ($Mode -eq 'worker') {
        $summary = Invoke-WorkerRun -WorkerLogPath $paths.log_path -WorkerResultPath $paths.result_path
        $scriptExitCode = if ($summary.succeeded) { 0 } else { 1 }
    }
    elseif ($Mode -eq 'direct') {
        $workerResult = Invoke-WorkerRun -WorkerLogPath $paths.log_path -WorkerResultPath $paths.result_path
        $summary.log_path = $paths.log_path
        $summary.result_path = $paths.result_path
        $summary.worker_result = $workerResult
        $summary.worker_exit_code = if ($workerResult.succeeded) { 0 } else { 1 }
        $summary.run_status = if ($workerResult.succeeded) { 'passed' } else { 'failed' }
        $summary.succeeded = [bool]$workerResult.succeeded
        $summary.status = if ($workerResult.succeeded) { 'pass' } else { 'fail' }
        $summary.message = if ($workerResult.succeeded) {
            'Direct preflight retest completed successfully.'
        }
        else {
            'Direct preflight retest completed with failures.'
        }
    }
    else {
        $pwshCommand = Get-Command pwsh -ErrorAction SilentlyContinue
        if ($null -eq $pwshCommand) {
            throw 'pwsh executable was not found in PATH.'
        }

        $processInfo = [System.Diagnostics.ProcessStartInfo]::new()
        $processInfo.FileName = $pwshCommand.Source
        $processInfo.WorkingDirectory = $repoRoot
        $processInfo.UseShellExecute = $false
        $processInfo.RedirectStandardOutput = $true
        $processInfo.RedirectStandardError = $true
        $processArgs = @(
            '-NoLogo'
            '-NoProfile'
            '-NonInteractive'
            '-ExecutionPolicy'
            'Bypass'
            '-File'
            $PSCommandPath
            '-Mode'
            'worker'
            '-LogPath'
            $paths.log_path
            '-ResultPath'
            $paths.result_path
        )
        $quotedProcessArgs = @($processArgs | ForEach-Object {
            '"' + ([string]$_).Replace('"', '\"') + '"'
        })
        $processInfo.Arguments = [string]::Join(' ', $quotedProcessArgs)

        $process = [System.Diagnostics.Process]::Start($processInfo)
        if ($null -eq $process) {
            throw 'Failed to start detached worker process.'
        }

        $stdOut = $process.StandardOutput.ReadToEnd()
        $stdErr = $process.StandardError.ReadToEnd()
        $process.WaitForExit()

        $workerExitCode = [int]$process.ExitCode

        $summary.log_path = $paths.log_path
        $summary.result_path = $paths.result_path
        $summary.worker_exit_code = $workerExitCode

        if (Test-Path -LiteralPath $paths.result_path) {
            $summary.worker_result = Get-Content -LiteralPath $paths.result_path -Raw | ConvertFrom-Json
        }

        if ($workerExitCode -eq 0 -and $null -ne $summary.worker_result -and [bool]$summary.worker_result.succeeded) {
            $summary.run_status = 'passed'
            $summary.succeeded = $true
            $summary.status = 'pass'
            $summary.message = 'Detached preflight retest completed successfully.'
        }
        else {
            $summary.run_status = 'failed'
            $summary.succeeded = $false
            $summary.status = 'fail'
            $summary.message = 'Detached preflight retest completed with failures.'
            if ([string]::IsNullOrWhiteSpace([string]$summary.error_message) -and -not [string]::IsNullOrWhiteSpace($stdErr)) {
                $summary.error_message = $stdErr.Trim()
                $summary.error_type = 'WorkerStandardError'
            }
        }

        if (-not [string]::IsNullOrWhiteSpace($stdOut) -and $null -eq $summary.worker_result) {
            $summary.worker_result = $stdOut.Trim()
        }
    }
}
catch {
    $summary.error_type = $_.Exception.GetType().FullName
    $summary.error_message = $_.Exception.Message
    $summary.run_status = 'error'
    $summary.status = 'fail'
    $summary.succeeded = $false
    $scriptExitCode = 1
}
finally {
    $summary.duration_ms = [int][Math]::Round(((Get-Date) - $startedAt).TotalMilliseconds)
    [PSCustomObject]$summary | ConvertTo-Json -Depth 10 | Write-Output
}

if ($Mode -eq 'worker') {
    exit $scriptExitCode
}
