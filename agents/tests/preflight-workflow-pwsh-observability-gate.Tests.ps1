Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'preflight-workflow-pwsh-observability-gate.ps1' {
    BeforeAll {
        $scriptPath = Join-Path $PSScriptRoot '..\preflight\preflight-workflow-pwsh-observability-gate.ps1'
        $projectRoot = Join-Path $PSScriptRoot '..\..\..'
    }

    It 'returns pass summary for current workflow observability contract' {
        $result = & $scriptPath -ProjectRoot $projectRoot -EmitJson | ConvertFrom-Json

        [bool]$result.succeeded | Should -Be $true
        [string]$result.status | Should -Be 'pass'
        [int]$result.checks_passed | Should -Be ([int]$result.checks_total)
        @($result.failed_checks).Count | Should -Be 0
    }
}
