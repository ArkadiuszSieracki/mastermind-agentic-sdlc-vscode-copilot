Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'invoke-isolated-powershell.ps1' {
    BeforeAll {
        $scriptPath = Join-Path $PSScriptRoot '..\invoke-isolated-powershell.ps1'
        $artifactConfigSource = Join-Path $PSScriptRoot '..\..\..\.mastermind\config\artifact-paths.json'
    }

    It 'PASS: lambda zwraca wynik i skrypt zwraca succeeded=true oraz tworzy log/result' {
        $tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
        New-Item -Path $tempRoot -ItemType Directory -Force | Out-Null

        $payloadPath = Join-Path $tempRoot 'payload.json'
        $logPath = Join-Path $tempRoot 'worker.log'
        $resultPath = Join-Path $tempRoot 'result.json'

        $lambdaText = @'
function lambda {
    param($input)

    return @{
        value = 'ok'
    }
}
'@

        $rawJson = & $scriptPath -Mode detached -ScriptBlockText $lambdaText -PayloadPath $payloadPath -LogPath $logPath -ResultPath $resultPath -TimeoutSec 30 -NoTelemetryWindow -NoWorkerWindow -EmitJson
        $result = $rawJson | ConvertFrom-Json

        [bool]$result.succeeded | Should -Be $true
        Test-Path $result.log_path | Should -Be $true
        Test-Path $result.result_path | Should -Be $true

        [int]$result.parent_pid | Should -BeGreaterThan 0
        [int]$result.worker_pid | Should -BeGreaterThan 0
        [int]$result.telemetry_window_pid | Should -Be 0

        @($result.worker_telemetry).Count | Should -BeGreaterThan 0
        [int]$result.worker_telemetry_samples | Should -BeGreaterThan 0
        (($result.worker_telemetry -join "`n") -as [string]) | Should -Match '\['
        (($result.worker_telemetry -join "`n") -as [string]) | Should -Match '\]'

        { $rawJson | ConvertFrom-Json | Out-Null } | Should -Not -Throw

        Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'FAIL: lambda rzuca wyjatek i skrypt zwraca succeeded=false z error_message' {
        $tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
        New-Item -Path $tempRoot -ItemType Directory -Force | Out-Null

        $payloadPath = Join-Path $tempRoot 'payload.json'
        $logPath = Join-Path $tempRoot 'worker.log'
        $resultPath = Join-Path $tempRoot 'result.json'

        $lambdaText = @'
function lambda {
    param($input)

    throw 'planned failure'
}
'@

        $result = & $scriptPath -Mode detached -ScriptBlockText $lambdaText -PayloadPath $payloadPath -LogPath $logPath -ResultPath $resultPath -TimeoutSec 30 -NoTelemetryWindow -NoWorkerWindow -EmitJson | ConvertFrom-Json

        [bool]$result.succeeded | Should -Be $false
        [string]$result.error_message | Should -Match '.'

        Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'TIMEOUT: worker przekracza TimeoutSec i runner zwraca succeeded=false z error_type=Timeout oraz telemetry' {
        $tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
        New-Item -Path $tempRoot -ItemType Directory -Force | Out-Null

        $payloadPath = Join-Path $tempRoot 'payload.json'
        $logPath     = Join-Path $tempRoot 'worker.log'
        $resultPath  = Join-Path $tempRoot 'result.json'

        $lambdaText = @'
function lambda {
    param($input)
    Start-Sleep -Seconds 999
}
'@

        $rawJson = & $scriptPath -Mode detached -ScriptBlockText $lambdaText `
            -PayloadPath $payloadPath -LogPath $logPath -ResultPath $resultPath `
            -TimeoutSec 3 -NoTelemetryWindow -NoWorkerWindow -EmitJson
        $result = $rawJson | ConvertFrom-Json

        [bool]$result.succeeded    | Should -Be $false
        [string]$result.error_type | Should -Be 'Timeout'
        [int]$result.worker_pid    | Should -BeGreaterThan 0
        [int]$result.telemetry_window_pid | Should -Be 0
        @($result.worker_telemetry).Count     | Should -BeGreaterThan 0
        [int]$result.worker_telemetry_samples | Should -BeGreaterThan 0
        { $rawJson | ConvertFrom-Json | Out-Null } | Should -Not -Throw

        Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'HISTORY: po wykonaniu dopisuje wpis JSONL z minimalnym zestawem pol' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.mastermind\config' -Force | Out-Null
            Copy-Item -Path $artifactConfigSource -Destination '.mastermind\config\artifact-paths.json' -Force

            $tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
            New-Item -Path $tempRoot -ItemType Directory -Force | Out-Null

            $payloadPath = Join-Path $tempRoot 'payload.json'
            $logPath = Join-Path $tempRoot 'worker.log'
            $resultPath = Join-Path $tempRoot 'result.json'

            $lambdaText = @'
function lambda {
    param($input)
    return @{ value = 'ok-history' }
}
'@

            & $scriptPath -Mode direct -ScriptBlockText $lambdaText -PayloadPath $payloadPath -LogPath $logPath -ResultPath $resultPath -TimeoutSec 30 -EmitJson | Out-Null

            $historyPath = '.mastermind\powershell-execution-history.jsonl'
            Test-Path $historyPath | Should -Be $true

            $lines = @(Get-Content -Path $historyPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            $lines.Count | Should -BeGreaterThan 0
            $entry = $lines[$lines.Count - 1] | ConvertFrom-Json

            [string]$entry.lambda_name | Should -Be 'lambda'
            [string]$entry.iteration_id | Should -Be ''
            [string]$entry.domain | Should -Be 'general'
            [string]$entry.mode | Should -Be 'direct'
            [string]$entry.status | Should -Match '.'
            [bool]$entry.succeeded | Should -Be $true
            [int]$entry.duration_ms | Should -BeGreaterThan 0
            [int]$entry.parent_pid | Should -BeGreaterThan 0
            [int]$entry.worker_pid | Should -BeGreaterThan 0
            [string]$entry.log_path | Should -Be $logPath
            [string]$entry.result_path | Should -Be $resultPath
            ([string]$entry.instruction_hash).Length | Should -Be 64

            Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
        finally {
            Pop-Location
        }
    }

    It 'HISTORY: wpis zawiera iteration_id i domain pobrane z payload summary' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.mastermind\config' -Force | Out-Null
            Copy-Item -Path $artifactConfigSource -Destination '.mastermind\config\artifact-paths.json' -Force

            $tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
            New-Item -Path $tempRoot -ItemType Directory -Force | Out-Null

            $payloadPath = Join-Path $tempRoot 'payload.json'
            $logPath = Join-Path $tempRoot 'worker.log'
            $resultPath = Join-Path $tempRoot 'result.json'

            Set-Content -Path $payloadPath -Value @(
                '{',
                '  "lambda_name": "workflow-finalize",',
                '  "summary": {',
                '    "iteration_id": "it-history-42",',
                '    "domain": "wizard"',
                '  },',
                '  "input": null,',
                '  "instruction_text": "function lambda { param($input) return @{ value = ''ok'' } }"',
                '}'
            )

            $lambdaText = @'
function lambda {
    param($input)
    return @{ value = 'ok-with-summary' }
}
'@

            & $scriptPath -Mode direct -LambdaName 'workflow-it-history-999-finalize' -ScriptBlockText $lambdaText -PayloadPath $payloadPath -LogPath $logPath -ResultPath $resultPath -TimeoutSec 30 -EmitJson | Out-Null

            $historyPath = '.mastermind\powershell-execution-history.jsonl'
            Test-Path $historyPath | Should -Be $true

            $lines = @(Get-Content -Path $historyPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            $lines.Count | Should -BeGreaterThan 0
            $entry = $lines[$lines.Count - 1] | ConvertFrom-Json

            [string]$entry.iteration_id | Should -Be 'it-history-42'
            [string]$entry.domain | Should -Be 'wizard'

            Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
        finally {
            Pop-Location
        }
    }
}
