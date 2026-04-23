Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Start-PwshProcessWithFallback {
    param(
        [string]$PreferredExecutable,
        [string[]]$ArgumentList,
        [ValidateSet('Normal', 'Hidden', 'Minimized', 'Maximized')]
        [string]$WindowStyle = 'Normal'
    )

    $effectiveArgumentList = @($ArgumentList)
    if ((@($effectiveArgumentList | Where-Object { $_ -eq '-NonInteractive' }).Count) -eq 0) {
        $effectiveArgumentList = @('-NonInteractive') + $effectiveArgumentList
    }

    try { return Start-Process -FilePath $PreferredExecutable -ArgumentList $effectiveArgumentList -WindowStyle $WindowStyle -PassThru -ErrorAction Stop }
    catch {
        $powershellCommand = Get-Command powershell -ErrorAction SilentlyContinue
        if ($null -eq $powershellCommand -or [string]::IsNullOrWhiteSpace([string]$powershellCommand.Source)) { throw }
        return Start-Process -FilePath $powershellCommand.Source -ArgumentList $effectiveArgumentList -WindowStyle $WindowStyle -PassThru -ErrorAction Stop
    }
}

function Invoke-DetachedMode {
    param(
        [string]$ResolvedPayloadPath,
        [string]$ResolvedLogPath,
        [string]$ResolvedResultPath,
        [string]$ResolvedScriptBlockText,
        [string]$ResolvedLambdaName,
        [string]$CurrentScriptPath,
        [int]$TimeoutSec,
        [bool]$EnableTelemetryWindow = $true,
        [bool]$EnableWorkerWindow = $true,
        [object]$PayloadObj
    )

    $payloadDirectory = Split-Path -Path $ResolvedPayloadPath -Parent
    if (-not [string]::IsNullOrWhiteSpace($payloadDirectory)) { New-Item -Path $payloadDirectory -ItemType Directory -Force | Out-Null }
    $existingPayloadInput = $null
    if ($null -ne $PayloadObj -and $null -ne $PayloadObj.PSObject.Properties['input']) { $existingPayloadInput = $PayloadObj.input }

    $normalizedPayload = [ordered]@{
        script_block_text = $ResolvedScriptBlockText
        lambda_name = $ResolvedLambdaName
        input = $existingPayloadInput
    }

    ([PSCustomObject]$normalizedPayload) | ConvertTo-Json -Depth 16 | Set-Content -Path $ResolvedPayloadPath -Encoding utf8

    $pwshCommand = (Get-Command pwsh -ErrorAction SilentlyContinue)
    if ($null -eq $pwshCommand) { throw 'pwsh executable is not available in PATH.' }
    $workerArgs = @(
        '-NonInteractive'
        '-NoProfile'
        '-ExecutionPolicy'
        'Bypass'
        '-File'
        $CurrentScriptPath
        '-Mode'
        'worker'
        '-PayloadPath'
        $ResolvedPayloadPath
        '-LogPath'
        $ResolvedLogPath
        '-ResultPath'
        $ResolvedResultPath
        '-LambdaName'
        $ResolvedLambdaName
    )

    $workerWindowStyle = if ($EnableWorkerWindow) { 'Normal' } else { 'Hidden' }
    $workerProcess = Start-PwshProcessWithFallback -PreferredExecutable $pwshCommand.Source -ArgumentList $workerArgs -WindowStyle $workerWindowStyle
    $timedOut = $false
    $telemetryWindowPid = 0

    if ($EnableTelemetryWindow) {
        try {
            $telemetryScriptPath = New-DefaultPath -Prefix 'isolated_ps_telemetry' -Suffix '.ps1'
            $telemetryScriptText = @'
param([int]$WorkerPid)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$lastCpuSeconds = 0.0
$lastSampleAt = Get-Date
function New-Bar { param([double]$Percent,[int]$Width = 10) $n=[Math]::Min(100.0,[Math]::Max(0.0,$Percent)); $f=[int][Math]::Round(($n/100.0)*$Width); if($f -lt 0){$f=0}; if($f -gt $Width){$f=$Width}; '[' + ('#' * $f) + ('.' * ($Width - $f)) + ']' }
try {
    while ($true) {
        $proc = Get-Process -Id $WorkerPid -ErrorAction Stop
        Clear-Host
        ('worker pid={0} telemetry pid={1}' -f $WorkerPid, $PID) | Write-Host
        $sampleAt = Get-Date
        $cpuNowSec = $proc.TotalProcessorTime.TotalSeconds
        $sampleDeltaSec = ($sampleAt - $lastSampleAt).TotalSeconds
        $cpuPercent = 0.0
        if ($sampleDeltaSec -gt 0) {
            $cpuDelta = $cpuNowSec - $lastCpuSeconds
            $coreCount = [double][Environment]::ProcessorCount
            if ($coreCount -gt 0) { $cpuPercent = ($cpuDelta / ($sampleDeltaSec * $coreCount)) * 100.0 }
        }
        $memMb = [int][Math]::Round(($proc.WorkingSet64 / 1MB), 0)
        $cpuBar = New-Bar -Percent $cpuPercent -Width 10
        $memBar = New-Bar -Percent ([Math]::Min(100.0, ($memMb / 1024.0) * 100.0)) -Width 10
        ('pid={0} cpu={1} {2:N1}% mem={3} {4}MB' -f $WorkerPid, $cpuBar, $cpuPercent, $memBar, $memMb) | Write-Host
        $lastCpuSeconds = $cpuNowSec
        $lastSampleAt = $sampleAt
        Start-Sleep -Milliseconds 250
    }
}
catch {
}
'@
            Set-Content -Path $telemetryScriptPath -Value $telemetryScriptText -Encoding utf8
            $telemetryArgs = @('-NonInteractive', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $telemetryScriptPath, '-WorkerPid', $workerProcess.Id)
            $telemetryProc = Start-PwshProcessWithFallback -PreferredExecutable $pwshCommand.Source -ArgumentList $telemetryArgs -WindowStyle 'Normal'
            $telemetryWindowPid = [int]$telemetryProc.Id
        }
        catch {
            $telemetryWindowPid = 0
        }
    }
    $telemetryLines = New-Object 'System.Collections.Generic.List[string]'
    $telemetrySamples = 0
    $waitStartedAt = Get-Date
    $lastCpuSeconds = 0.0
    $lastSampleAt = $waitStartedAt

    while (-not $workerProcess.HasExited) {
        $elapsedSec = ((Get-Date) - $waitStartedAt).TotalSeconds
        if ($elapsedSec -ge $TimeoutSec) {
            $timedOut = $true
            try {
                Stop-Process -Id $workerProcess.Id -Force -ErrorAction Stop
            }
            catch {
            }
            break
        }

        try {
            $procSample = Get-Process -Id $workerProcess.Id -ErrorAction Stop
            $sampleAt = Get-Date
            $cpuNowSec = $procSample.TotalProcessorTime.TotalSeconds
            $sampleDeltaSec = ($sampleAt - $lastSampleAt).TotalSeconds
            $cpuPercent = 0.0
            if ($sampleDeltaSec -gt 0) {
                $cpuDelta = $cpuNowSec - $lastCpuSeconds
                $coreCount = [double][Environment]::ProcessorCount
                if ($coreCount -gt 0) { $cpuPercent = ($cpuDelta / ($sampleDeltaSec * $coreCount)) * 100.0 }
            }

            $memMb = [int][Math]::Round(($procSample.WorkingSet64 / 1MB), 0)
            $cpuBar = New-AsciiBar -Percent $cpuPercent -Width 10
            $memBar = New-AsciiBar -Percent ([Math]::Min(100.0, ($memMb / 1024.0) * 100.0)) -Width 10
            $line = 'pid={0} cpu={1} {2:N1}% mem={3} {4}MB' -f $workerProcess.Id, $cpuBar, $cpuPercent, $memBar, $memMb
            [void]$telemetryLines.Add($line)
            $telemetrySamples = $telemetrySamples + 1
            $lastCpuSeconds = $cpuNowSec
            $lastSampleAt = $sampleAt
        }
        catch {
            # telemetry is best-effort and must not fail runner
        }
        Start-Sleep -Milliseconds 250
        $workerProcess.Refresh()
    }

    $workerExitCode = $null
    try { $workerExitCode = [int]$workerProcess.ExitCode } catch {}
    $workerResultObj = Read-JsonFile -Path $ResolvedResultPath

    $detachedResult = [ordered]@{
        worker_pid = [int]$workerProcess.Id
        telemetry_window_pid = [int]$telemetryWindowPid
        worker_telemetry = @($telemetryLines.ToArray())
        worker_telemetry_samples = [int]$telemetrySamples
        worker_exit_code = $workerExitCode
        result_path = $ResolvedResultPath
        log_path = $ResolvedLogPath
    }

    if ($timedOut) {
        $detachedResult.status = 'fail'
        $detachedResult.succeeded = $false
        $detachedResult.message = "Worker timed out after $TimeoutSec seconds."
        $detachedResult.error_type = 'Timeout'
        $detachedResult.error_message = "Worker process did not finish within timeout: $TimeoutSec sec"
    }
    elseif ($null -eq $workerResultObj) {
        $detachedResult.status = 'fail'
        $detachedResult.succeeded = $false
        $detachedResult.message = 'Worker finished without producing result JSON.'
        $detachedResult.error_type = 'WorkerResultMissing'
        $detachedResult.error_message = "Result file not found or invalid JSON: $ResolvedResultPath"
    }
    else {
        $detachedResult.status = [string]$workerResultObj.status
        $detachedResult.succeeded = [bool]$workerResultObj.succeeded
        $detachedResult.message = [string]$workerResultObj.message
        $detachedResult.error_type = if ($null -ne $workerResultObj.PSObject.Properties['error_type']) { [string]$workerResultObj.error_type } else { '' }
        $detachedResult.error_message = if ($null -ne $workerResultObj.PSObject.Properties['error_message']) { [string]$workerResultObj.error_message } else { '' }
    }

    return $detachedResult
}
