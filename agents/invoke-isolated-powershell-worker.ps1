Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-WorkerCore {
    param(
        [string]$ResolvedPayloadPath,
        [string]$ResolvedLogPath,
        [string]$ResolvedResultPath,
        [string]$ResolvedScriptBlockText,
        [string]$ResolvedLambdaName
    )

    $workerStartedAt = Get-Date
    $workerResult = [ordered]@{
        status = 'fail'
        succeeded = $false
        message = 'Worker execution failed.'
        error_type = ''
        error_message = ''
        duration_ms = 0
        lambda_name = $ResolvedLambdaName
        output = $null
    }

    $transcriptStarted = $false

    try {
        $logDirectory = Split-Path -Path $ResolvedLogPath -Parent
        if (-not [string]::IsNullOrWhiteSpace($logDirectory)) {
            New-Item -Path $logDirectory -ItemType Directory -Force | Out-Null
        }

        Start-Transcript -Path $ResolvedLogPath -Append -Force | Out-Null
        $transcriptStarted = $true

        $payloadObject = Read-JsonFile -Path $ResolvedPayloadPath
        $payloadInput = $null
        if ($null -ne $payloadObject -and $null -ne $payloadObject.PSObject.Properties['input']) {
            $payloadInput = $payloadObject.input
        }

        $callContext = [ordered]@{}
        $scriptBlock = [ScriptBlock]::Create($ResolvedScriptBlockText)
        $initialOutput = . $scriptBlock

        $callable = $null
        if ($callContext.Contains($ResolvedLambdaName)) {
            $candidate = $callContext[$ResolvedLambdaName]
            if ($candidate -is [scriptblock]) {
                $callable = $candidate
            }
        }

        if ($null -eq $callable) {
            $functionItem = Get-Item -Path ("Function:{0}" -f $ResolvedLambdaName) -ErrorAction SilentlyContinue
            if ($null -ne $functionItem -and $functionItem.ScriptBlock -is [scriptblock]) {
                $callable = $functionItem.ScriptBlock
            }
        }

        if ($null -eq $callable -and $initialOutput -is [scriptblock]) {
            $callable = $initialOutput
        }

        if ($null -eq $callable) {
            $structuredOutput = $null
            if ($null -ne $initialOutput -and $initialOutput -isnot [string]) {
                $structuredOutput = $initialOutput
            }
            elseif ($initialOutput -is [string]) {
                try {
                    $parsed = $initialOutput | ConvertFrom-Json -ErrorAction Stop
                    if ($null -ne $parsed) {
                        $structuredOutput = $parsed
                    }
                }
                catch {
                }
            }

            $hasStatus = $false
            $hasSucceeded = $false
            if ($null -ne $structuredOutput) {
                $hasStatus = $null -ne $structuredOutput.PSObject.Properties['status']
                $hasSucceeded = $null -ne $structuredOutput.PSObject.Properties['succeeded']
            }

            if ($hasStatus -and $hasSucceeded) {
                $workerResult.output = $structuredOutput
                $workerResult.status = [string]$structuredOutput.status
                $workerResult.succeeded = [bool]$structuredOutput.succeeded
                if ($null -ne $structuredOutput.PSObject.Properties['message']) {
                    $workerResult.message = [string]$structuredOutput.message
                }
                else {
                    $workerResult.message = "Lambda '$ResolvedLambdaName' was not found. Structured script summary propagated."
                }
                if ($null -ne $structuredOutput.PSObject.Properties['error_type']) {
                    $workerResult.error_type = [string]$structuredOutput.error_type
                }
                if ($null -ne $structuredOutput.PSObject.Properties['error_message']) {
                    $workerResult.error_message = [string]$structuredOutput.error_message
                }
            }
            else {
                $workerResult.message = "Lambda '$ResolvedLambdaName' was not found. Returning script output directly."
                $workerResult.output = $initialOutput
                $workerResult.status = 'pass'
                $workerResult.succeeded = $true
            }
        }
        else {
            $lambdaOutput = & $callable $payloadInput
            $workerResult.output = $lambdaOutput
            $workerResult.message = "Lambda '$ResolvedLambdaName' executed successfully."
            $workerResult.status = 'pass'
            $workerResult.succeeded = $true
        }
    }
    catch {
        $workerResult.status = 'fail'
        $workerResult.succeeded = $false
        $workerResult.message = 'Worker execution failed.'
        $workerResult.error_type = $_.Exception.GetType().FullName
        $workerResult.error_message = $_.Exception.Message
    }
    finally {
        if ($transcriptStarted) {
            try {
                Stop-Transcript | Out-Null
            }
            catch {
            }
        }

        $workerResult.duration_ms = [int][Math]::Round(((Get-Date) - $workerStartedAt).TotalMilliseconds)

        $resultDirectory = Split-Path -Path $ResolvedResultPath -Parent
        if (-not [string]::IsNullOrWhiteSpace($resultDirectory)) {
            New-Item -Path $resultDirectory -ItemType Directory -Force | Out-Null
        }

        ([PSCustomObject]$workerResult) | ConvertTo-Json -Depth 16 | Set-Content -Path $ResolvedResultPath -Encoding utf8
    }

    return ([PSCustomObject]$workerResult)
}
