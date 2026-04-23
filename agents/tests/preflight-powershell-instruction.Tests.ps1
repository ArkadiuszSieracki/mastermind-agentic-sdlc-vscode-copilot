Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'preflight-powershell-instruction.ps1' {
    BeforeAll {
        $scriptPath = Join-Path $PSScriptRoot '..\preflight-powershell-instruction.ps1'
    }

    It 'returns PASS for instruction with try/catch/finally and all summary fields' {
        $instruction = @'
$startedAt = Get-Date
$summary = [ordered]@{
    status = 'fail'
    succeeded = $false
    message = 'Execution failed.'
    error_type = ''
    error_message = ''
    duration_ms = 0
}

try {
    $summary.status = 'pass'
    $summary.succeeded = $true
    $summary.message = 'Execution succeeded.'
}
catch {
    $summary.error_type = $_.Exception.GetType().FullName
    $summary.error_message = $_.Exception.Message
}
finally {
    $summary.duration_ms = [int][Math]::Round(((Get-Date) - $startedAt).TotalMilliseconds)
    [PSCustomObject]$summary | ConvertTo-Json -Depth 4 | Write-Output
}
'@

        $result = & $scriptPath -InstructionText $instruction -EmitJson -NoFailOnIssues | ConvertFrom-Json
        $failedMessages = @($result.messages | Where-Object { $_ -like 'FAIL:*' })

        [string]$result.status | Should -Be 'pass'
        [bool]$result.succeeded | Should -Be $true
        $failedMessages.Count | Should -Be 0
    }

    It 'returns FAIL when finally block is missing' {
        $instruction = @'
$summary = [ordered]@{
    status = 'fail'
    succeeded = $false
    message = 'Execution failed.'
    error_type = ''
    error_message = ''
    duration_ms = 0
}

try {
    $summary.status = 'pass'
}
catch {
    $summary.error_type = $_.Exception.GetType().FullName
}
'@

        $result = & $scriptPath -InstructionText $instruction -EmitJson -NoFailOnIssues | ConvertFrom-Json

        [string]$result.status | Should -Be 'fail'
        [bool]$result.succeeded | Should -Be $false
        ($result.messages -join "`n") | Should -Match 'Missing finally block\.'
    }

    It 'returns FAIL when summary fields are missing' {
        $instruction = @'
$summary = [ordered]@{
    status = 'fail'
}

try {
    $summary.status = 'pass'
}
catch {
}
finally {
    [PSCustomObject]$summary | ConvertTo-Json -Depth 4 | Write-Output
}
'@

        $result = & $scriptPath -InstructionText $instruction -EmitJson -NoFailOnIssues | ConvertFrom-Json
        $messages = ($result.messages -join "`n")

        [string]$result.status | Should -Be 'fail'
        [bool]$result.succeeded | Should -Be $false
        $messages | Should -Match "Missing summary field 'succeeded'\."
        $messages | Should -Match "Missing summary field 'message'\."
        $messages | Should -Match "Missing summary field 'error_type'\."
        $messages | Should -Match "Missing summary field 'error_message'\."
        $messages | Should -Match "Missing summary field 'duration_ms'\."
    }

    It 'returns FAIL when invoked without InstructionText and InstructionFile' {
        $result = & $scriptPath -EmitJson -NoFailOnIssues | ConvertFrom-Json

        [string]$result.status | Should -Be 'fail'
        [bool]$result.succeeded | Should -Be $false
        [string]$result.message | Should -Match 'Validation crashed during preflight\.'
        (@($result.messages | Where-Object { $_ -match 'InstructionText is required' }).Count -gt 0) | Should -Be $true
    }
}
