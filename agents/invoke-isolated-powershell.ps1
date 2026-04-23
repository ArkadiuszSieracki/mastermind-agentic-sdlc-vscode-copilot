[CmdletBinding()]
param(
    [ValidateSet('detached', 'direct', 'worker')]
    [string]$Mode = 'detached',

    [string]$ScriptBlockText,
    [string]$ScriptBlockFile,
    [string]$LambdaName = 'lambda',
    [string]$PayloadPath,
    [string]$LogPath,
    [string]$ResultPath,
    [int]$TimeoutSec = 300,
    [switch]$NoTelemetryWindow,
    [switch]$NoWorkerWindow,
    [switch]$EmitJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'invoke-isolated-powershell-helpers.ps1')
. (Join-Path $PSScriptRoot 'invoke-isolated-powershell-worker.ps1')
. (Join-Path $PSScriptRoot 'invoke-isolated-powershell-detached.ps1')
. (Join-Path $PSScriptRoot 'get-artifact-paths.ps1')

function Get-InstructionHash {
    param(
        [string]$ScriptBlockText,
        [object]$Payload
    )

    $textToHash = ''
    if (-not [string]::IsNullOrWhiteSpace($ScriptBlockText)) {
        $textToHash = $ScriptBlockText
    }
    elseif ($null -ne $Payload -and $null -ne $Payload.PSObject.Properties['instruction_text']) {
        $payloadInstruction = [string]$Payload.instruction_text
        if (-not [string]::IsNullOrWhiteSpace($payloadInstruction)) {
            $textToHash = $payloadInstruction
        }
    }

    if ([string]::IsNullOrWhiteSpace($textToHash)) {
        return ''
    }

    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($textToHash)
        $hashBytes = $sha.ComputeHash($bytes)
        return ([System.BitConverter]::ToString($hashBytes).Replace('-', '').ToLowerInvariant())
    }
    finally {
        $sha.Dispose()
    }
}

function Resolve-ExecutionIterationId {
    param(
        [object]$Payload,
        [string]$ResolvedLambdaName
    )

    $iterationId = ''

    if ($null -ne $Payload) {
        if ($null -ne $Payload.PSObject.Properties['summary'] -and $null -ne $Payload.summary) {
            $summary = $Payload.summary
            if ($null -ne $summary.PSObject.Properties['iteration_id'] -and $summary.iteration_id) {
                $iterationId = [string]$summary.iteration_id
            }
        }

        if ([string]::IsNullOrWhiteSpace($iterationId) -and $null -ne $Payload.PSObject.Properties['input'] -and $null -ne $Payload.input) {
            $inputObj = $Payload.input
            if ($null -ne $inputObj.PSObject.Properties['summary'] -and $null -ne $inputObj.summary) {
                $inputSummary = $inputObj.summary
                if ($null -ne $inputSummary.PSObject.Properties['iteration_id'] -and $inputSummary.iteration_id) {
                    $iterationId = [string]$inputSummary.iteration_id
                }
            }

            if ([string]::IsNullOrWhiteSpace($iterationId) -and $null -ne $inputObj.PSObject.Properties['iteration_id'] -and $inputObj.iteration_id) {
                $iterationId = [string]$inputObj.iteration_id
            }
        }

        if ([string]::IsNullOrWhiteSpace($iterationId) -and $null -ne $Payload.PSObject.Properties['iteration_id'] -and $Payload.iteration_id) {
            $iterationId = [string]$Payload.iteration_id
        }
    }

    if ([string]::IsNullOrWhiteSpace($iterationId) -and -not [string]::IsNullOrWhiteSpace($ResolvedLambdaName) -and $ResolvedLambdaName -match '(it-[a-zA-Z0-9_\-]+)') {
        $iterationId = [string]$Matches[1]
    }

    return $iterationId
}

function Resolve-ExecutionDomain {
    param(
        [object]$Payload
    )

    $domain = ''

    if ($null -ne $Payload) {
        if ($null -ne $Payload.PSObject.Properties['summary'] -and $null -ne $Payload.summary) {
            $summary = $Payload.summary
            if ($null -ne $summary.PSObject.Properties['domain'] -and $summary.domain) {
                $domain = [string]$summary.domain
            }
        }

        if ([string]::IsNullOrWhiteSpace($domain) -and $null -ne $Payload.PSObject.Properties['input'] -and $null -ne $Payload.input) {
            $inputObj = $Payload.input
            if ($null -ne $inputObj.PSObject.Properties['summary'] -and $null -ne $inputObj.summary) {
                $inputSummary = $inputObj.summary
                if ($null -ne $inputSummary.PSObject.Properties['domain'] -and $inputSummary.domain) {
                    $domain = [string]$inputSummary.domain
                }
            }

            if ([string]::IsNullOrWhiteSpace($domain) -and $null -ne $inputObj.PSObject.Properties['domain'] -and $inputObj.domain) {
                $domain = [string]$inputObj.domain
            }
        }

        if ([string]::IsNullOrWhiteSpace($domain) -and $null -ne $Payload.PSObject.Properties['domain'] -and $Payload.domain) {
            $domain = [string]$Payload.domain
        }
    }

    if ([string]::IsNullOrWhiteSpace($domain)) {
        $domain = 'general'
    }

    return $domain
}

function Append-PowerShellExecutionHistory {
    param(
        [hashtable]$Summary,
        [string]$ExecutionMode,
        [string]$ResolvedLambdaName,
        [object]$Payload,
        [string]$ResolvedProjectRoot,
        [string]$ResolvedScriptBlockText
    )

    try {
        if ([string]::IsNullOrWhiteSpace($ResolvedProjectRoot)) {
            return
        }

        $artifactPaths = Get-ArtifactPaths -ProjectRoot $ResolvedProjectRoot
        $historyPath = [string]$artifactPaths['powershell_execution_history']
        if ([string]::IsNullOrWhiteSpace($historyPath)) {
            return
        }

        $historyDir = Split-Path -Path $historyPath -Parent
        if (-not [string]::IsNullOrWhiteSpace($historyDir)) {
            New-Item -ItemType Directory -Path $historyDir -Force | Out-Null
        }

        $iterationId = Resolve-ExecutionIterationId -Payload $Payload -ResolvedLambdaName $ResolvedLambdaName
        $domain = Resolve-ExecutionDomain -Payload $Payload

        $entry = [PSCustomObject]@{
            timestamp = (Get-Date).ToString('s')
            lambda_name = $ResolvedLambdaName
            iteration_id = $iterationId
            domain = $domain
            mode = $ExecutionMode
            status = [string]$Summary['status']
            succeeded = [bool]$Summary['succeeded']
            duration_ms = [int]$Summary['duration_ms']
            error_type = [string]$Summary['error_type']
            parent_pid = [int]$Summary['parent_pid']
            worker_pid = [int]$Summary['worker_pid']
            log_path = [string]$Summary['log_path']
            result_path = [string]$Summary['result_path']
            instruction_hash = Get-InstructionHash -ScriptBlockText $ResolvedScriptBlockText -Payload $Payload
        }

        Add-Content -Path $historyPath -Value ($entry | ConvertTo-Json -Compress) -Encoding UTF8
    }
    catch {
        # Defensive logging: history append must never fail the main runner outcome.
    }
}

$startedAt = Get-Date
$summary = [ordered]@{
    status = 'fail'
    succeeded = $false
    message = 'Execution failed.'
    error_type = ''
    error_message = ''
    duration_ms = 0
    parent_pid = [int]$PID
    worker_pid = [int]$PID
    telemetry_window_pid = 0
}

$resolvedLambdaName = $LambdaName
$resolvedPayloadPath = ''
$resolvedScriptBlockText = $ScriptBlockText
$payloadObj = $null
$projectRootForArtifacts = ''

if (Test-Path -Path (Join-Path (Resolve-Path '.').Path '.mastermind/config/artifact-paths.json')) {
    $projectRootForArtifacts = (Resolve-Path '.').Path
}
else {
    $projectRootForArtifacts = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
}

try {
    $resolvedLogPath = if (-not [string]::IsNullOrWhiteSpace($LogPath)) { $LogPath } else { New-DefaultPath -Prefix 'isolated_ps_log' -Suffix '.log' }
    $resolvedResultPath = if (-not [string]::IsNullOrWhiteSpace($ResultPath)) { $ResultPath } else { New-DefaultPath -Prefix 'isolated_ps_result' -Suffix '.json' }
    $resolvedPayloadPath = if (-not [string]::IsNullOrWhiteSpace($PayloadPath)) { $PayloadPath } else { New-DefaultPath -Prefix 'isolated_ps_payload' -Suffix '.json' }

    $payloadObj = Read-JsonFile -Path $resolvedPayloadPath

    if ($null -ne $payloadObj -and $null -ne $payloadObj.PSObject.Properties['lambda_name']) {
        $payloadLambdaName = [string]$payloadObj.lambda_name
        if (-not [string]::IsNullOrWhiteSpace($payloadLambdaName)) {
            $resolvedLambdaName = $payloadLambdaName
        }
    }

    $resolvedScriptBlockText = Resolve-ScriptBlockText -InlineText $ScriptBlockText -FilePath $ScriptBlockFile -Payload $payloadObj

    if ($Mode -eq 'detached') {
        $detachedResult = Invoke-DetachedMode `
            -ResolvedPayloadPath $resolvedPayloadPath `
            -ResolvedLogPath $resolvedLogPath `
            -ResolvedResultPath $resolvedResultPath `
            -ResolvedScriptBlockText $resolvedScriptBlockText `
            -ResolvedLambdaName $resolvedLambdaName `
            -CurrentScriptPath $MyInvocation.MyCommand.Path `
            -TimeoutSec $TimeoutSec `
            -EnableTelemetryWindow ([bool](-not $NoTelemetryWindow)) `
            -EnableWorkerWindow ([bool](-not $NoWorkerWindow)) `
            -PayloadObj $payloadObj
        foreach ($key in $detachedResult.Keys) { $summary[$key] = $detachedResult[$key] }
    }
    elseif ($Mode -eq 'worker') {
        $workerResult = Invoke-WorkerCore -ResolvedPayloadPath $resolvedPayloadPath -ResolvedLogPath $resolvedLogPath -ResolvedResultPath $resolvedResultPath -ResolvedScriptBlockText $resolvedScriptBlockText -ResolvedLambdaName $resolvedLambdaName

        $summary.status = [string]$workerResult.status
        $summary.succeeded = [bool]$workerResult.succeeded
        $summary.message = [string]$workerResult.message
        $summary.error_type = [string]$workerResult.error_type
        $summary.error_message = [string]$workerResult.error_message
        $summary.result_path = $resolvedResultPath
        $summary.log_path = $resolvedLogPath
        $summary.worker_exit_code = 0
    }
    else {
        $payloadDirectory = Split-Path -Path $resolvedPayloadPath -Parent
        if (-not [string]::IsNullOrWhiteSpace($payloadDirectory)) {
            New-Item -Path $payloadDirectory -ItemType Directory -Force | Out-Null
        }

        if (-not (Test-Path -Path $resolvedPayloadPath)) {
            ([PSCustomObject]@{
                    script_block_text = $resolvedScriptBlockText
                    lambda_name = $resolvedLambdaName
                    input = $null
                }) | ConvertTo-Json -Depth 16 | Set-Content -Path $resolvedPayloadPath -Encoding utf8
        }

        $workerResultInline = Invoke-WorkerCore -ResolvedPayloadPath $resolvedPayloadPath -ResolvedLogPath $resolvedLogPath -ResolvedResultPath $resolvedResultPath -ResolvedScriptBlockText $resolvedScriptBlockText -ResolvedLambdaName $resolvedLambdaName

        $summary.status = [string]$workerResultInline.status
        $summary.succeeded = [bool]$workerResultInline.succeeded
        $summary.message = [string]$workerResultInline.message
        $summary.error_type = [string]$workerResultInline.error_type
        $summary.error_message = [string]$workerResultInline.error_message
        $summary.result_path = $resolvedResultPath
        $summary.log_path = $resolvedLogPath
        $summary.worker_exit_code = 0
    }
}
catch {
    $summary.status = 'fail'
    $summary.succeeded = $false
    $summary.message = 'invoke-isolated-powershell execution failed.'
    $summary.error_type = $_.Exception.GetType().FullName
    $summary.error_message = $_.Exception.Message
}
finally {
    $summary.duration_ms = [int][Math]::Round(((Get-Date) - $startedAt).TotalMilliseconds)

    Append-PowerShellExecutionHistory `
        -Summary $summary `
        -ExecutionMode $Mode `
        -ResolvedLambdaName $resolvedLambdaName `
        -Payload $payloadObj `
        -ResolvedProjectRoot $projectRootForArtifacts `
        -ResolvedScriptBlockText $resolvedScriptBlockText

    $summaryObject = [PSCustomObject]$summary

    if ($EmitJson) {
        $summaryObject | ConvertTo-Json -Depth 16 | Write-Output
    }
    else {
        $summaryObject | ConvertTo-Json -Depth 16 | Write-Output
    }
}
