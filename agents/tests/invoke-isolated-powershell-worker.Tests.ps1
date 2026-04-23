Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'Invoke-WorkerCore' {
    BeforeAll {
        $helperPath = Join-Path $PSScriptRoot '..\invoke-isolated-powershell-helpers.ps1'
        . $helperPath

        $workerPath = Join-Path $PSScriptRoot '..\invoke-isolated-powershell-worker.ps1'
        . $workerPath

        function New-TempPaths {
            $root = Join-Path ([System.IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
            New-Item -Path $root -ItemType Directory -Force | Out-Null
            return [PSCustomObject]@{
                Root       = $root
                LogPath    = Join-Path $root 'worker.log'
                ResultPath = Join-Path $root 'result.json'
                PayloadPath = Join-Path $root 'payload.json'
            }
        }
    }

    It 'PASS: lambda zarejestrowana przez Function: zwraca status=pass i succeeded=true' {
        $paths = New-TempPaths

        $scriptText = @'
function lambda {
    param($input)
    return [PSCustomObject]@{ answer = 42 }
}
'@

        $result = Invoke-WorkerCore `
            -ResolvedPayloadPath $paths.PayloadPath `
            -ResolvedLogPath $paths.LogPath `
            -ResolvedResultPath $paths.ResultPath `
            -ResolvedScriptBlockText $scriptText `
            -ResolvedLambdaName 'lambda'

        [string]$result.status    | Should -Be 'pass'
        [bool]$result.succeeded   | Should -Be $true
        $result.output.answer     | Should -Be 42
        Test-Path $paths.ResultPath | Should -Be $true

        Remove-Item -Path $paths.Root -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'PASS: lambda zwrocona jako scriptblock z initialOutput' {
        $paths = New-TempPaths

        $scriptText = @'
{
    param($input)
    return [PSCustomObject]@{ result = 'direct-lambda' }
}
'@

        $result = Invoke-WorkerCore `
            -ResolvedPayloadPath $paths.PayloadPath `
            -ResolvedLogPath $paths.LogPath `
            -ResolvedResultPath $paths.ResultPath `
            -ResolvedScriptBlockText $scriptText `
            -ResolvedLambdaName 'lambda'

        [string]$result.status  | Should -Be 'pass'
        [bool]$result.succeeded | Should -Be $true
        [string]$result.output.result | Should -Be 'direct-lambda'

        Remove-Item -Path $paths.Root -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'FAIL: lambda rzuca wyjatek - status=fail i error_message niepusty' {
        $paths = New-TempPaths

        $scriptText = @'
function lambda {
    param($input)
    throw 'planned test failure'
}
'@

        $result = Invoke-WorkerCore `
            -ResolvedPayloadPath $paths.PayloadPath `
            -ResolvedLogPath $paths.LogPath `
            -ResolvedResultPath $paths.ResultPath `
            -ResolvedScriptBlockText $scriptText `
            -ResolvedLambdaName 'lambda'

        [string]$result.status    | Should -Be 'fail'
        [bool]$result.succeeded   | Should -Be $false
        [string]$result.error_message | Should -Match 'planned test failure'

        Remove-Item -Path $paths.Root -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'PROPAGATE: brak lambdy, structured summary z status=fail - propaguje fail' {
        $paths = New-TempPaths

        $scriptText = @'
[PSCustomObject]@{
    status        = 'fail'
    succeeded     = $false
    message       = 'inner script failure'
    error_type    = 'TestError'
    error_message = 'something went wrong inside'
}
'@

        $result = Invoke-WorkerCore `
            -ResolvedPayloadPath $paths.PayloadPath `
            -ResolvedLogPath $paths.LogPath `
            -ResolvedResultPath $paths.ResultPath `
            -ResolvedScriptBlockText $scriptText `
            -ResolvedLambdaName 'nonexistentlambda'

        [string]$result.status    | Should -Be 'fail'
        [bool]$result.succeeded   | Should -Be $false
        [string]$result.error_type | Should -Be 'TestError'
        [string]$result.error_message | Should -Be 'something went wrong inside'

        Remove-Item -Path $paths.Root -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'PROPAGATE: brak lambdy, structured summary z status=pass - propaguje pass' {
        $paths = New-TempPaths

        $scriptText = @'
[PSCustomObject]@{
    status    = 'pass'
    succeeded = $true
    message   = 'all good from inner script'
}
'@

        $result = Invoke-WorkerCore `
            -ResolvedPayloadPath $paths.PayloadPath `
            -ResolvedLogPath $paths.LogPath `
            -ResolvedResultPath $paths.ResultPath `
            -ResolvedScriptBlockText $scriptText `
            -ResolvedLambdaName 'nonexistentlambda'

        [string]$result.status  | Should -Be 'pass'
        [bool]$result.succeeded | Should -Be $true

        Remove-Item -Path $paths.Root -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'FALLBACK: brak lambdy i brak structured summary - status=pass z raw output' {
        $paths = New-TempPaths

        $scriptText = @'
'just a raw string output'
'@

        $result = Invoke-WorkerCore `
            -ResolvedPayloadPath $paths.PayloadPath `
            -ResolvedLogPath $paths.LogPath `
            -ResolvedResultPath $paths.ResultPath `
            -ResolvedScriptBlockText $scriptText `
            -ResolvedLambdaName 'nonexistentlambda'

        [string]$result.status  | Should -Be 'pass'
        [bool]$result.succeeded | Should -Be $true

        Remove-Item -Path $paths.Root -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'RESULT FILE: wynik jest zapisany jako poprawny JSON do result_path' {
        $paths = New-TempPaths

        $scriptText = @'
function lambda {
    param($input)
    return [PSCustomObject]@{ ok = $true }
}
'@

        Invoke-WorkerCore `
            -ResolvedPayloadPath $paths.PayloadPath `
            -ResolvedLogPath $paths.LogPath `
            -ResolvedResultPath $paths.ResultPath `
            -ResolvedScriptBlockText $scriptText `
            -ResolvedLambdaName 'lambda' | Out-Null

        Test-Path $paths.ResultPath | Should -Be $true
        $json = Get-Content $paths.ResultPath -Raw | ConvertFrom-Json
        [string]$json.status | Should -Be 'pass'
        [int]$json.duration_ms | Should -BeGreaterThan 0

        Remove-Item -Path $paths.Root -Recurse -Force -ErrorAction SilentlyContinue
    }
}
