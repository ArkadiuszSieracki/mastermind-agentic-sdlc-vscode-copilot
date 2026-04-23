Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'workflow-preflight.ps1' {
    BeforeAll {
        $scriptPath = Join-Path $PSScriptRoot '..\workflow-preflight.ps1'
    }

    It 'passes powershell-instruction-contract for valid powershell block in markdown' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\docs' -Force | Out-Null

            Set-Content -Path '.\.github\agents\preflight-powershell-instruction.ps1' -Value @(
                'param([string]$InstructionText, [switch]$EmitJson, [switch]$NoFailOnIssues)'
                'Set-StrictMode -Version Latest'
                '$ErrorActionPreference = ''Stop''' 
                '$hasFinally = $InstructionText -match ''(?ms)\bfinally\b'''
                '$result = [PSCustomObject]@{'
                '    status = $(if ($hasFinally) { ''pass'' } else { ''fail'' })'
                '    succeeded = $hasFinally'
                '    message = $(if ($hasFinally) { ''ok'' } else { ''missing finally'' })'
                '    messages = @($(if ($hasFinally) { ''PASS: test'' } else { ''FAIL: Missing finally block.'' }))'
                '}'
                '$result | ConvertTo-Json -Depth 4'
            )

            Set-Content -Path '.\docs\guide.md' -Value @(
                '# Guide'
                ''
                '```powershell'
                '$startedAt = Get-Date'
                '$summary = [ordered]@{'
                '  status = ''fail'''
                '  succeeded = $false'
                '  message = ''Execution failed.'''
                '  error_type = '''''
                '  error_message = '''''
                '  duration_ms = 0'
                '}'
                'try {'
                '  $summary.status = ''pass'''
                '} catch {'
                '  $summary.error_type = $_.Exception.GetType().FullName'
                '} finally {'
                '  $summary | ConvertTo-Json -Depth 4 | Write-Output'
                '}'
                '```'
            )

            $result = & $scriptPath -Paths 'docs/guide.md' -EmitJson -NoFailOnIssues | ConvertFrom-Json
            $contractCheck = $result.checks | Where-Object { $_.name -eq 'powershell-instruction-contract' }

            $contractCheck.passed | Should -Be $true
        }
        finally {
            Pop-Location
        }
    }

    It 'fails powershell-instruction-contract for invalid powershell block in markdown' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\docs' -Force | Out-Null

            Set-Content -Path '.\.github\agents\preflight-powershell-instruction.ps1' -Value @(
                'param([string]$InstructionText, [switch]$EmitJson, [switch]$NoFailOnIssues)'
                'Set-StrictMode -Version Latest'
                '$ErrorActionPreference = ''Stop''' 
                '$hasFinally = $InstructionText -match ''(?ms)\bfinally\b'''
                '$result = [PSCustomObject]@{'
                '    status = $(if ($hasFinally) { ''pass'' } else { ''fail'' })'
                '    succeeded = $hasFinally'
                '    message = $(if ($hasFinally) { ''ok'' } else { ''missing finally'' })'
                '    messages = @($(if ($hasFinally) { ''PASS: test'' } else { ''FAIL: Missing finally block.'' }))'
                '}'
                '$result | ConvertTo-Json -Depth 4'
            )

            Set-Content -Path '.\docs\invalid-guide.md' -Value @(
                '# Invalid Guide'
                ''
                '```powershell'
                '$summary = [ordered]@{'
                '  status = ''fail'''
                '  succeeded = $false'
                '  message = ''Execution failed.'''
                '  error_type = '''''
                '  error_message = '''''
                '  duration_ms = 0'
                '}'
                'try {'
                '  $summary.status = ''pass'''
                '} catch {'
                '  $summary.error_type = $_.Exception.GetType().FullName'
                '}'
                '```'
            )

            $result = & $scriptPath -Paths 'docs/invalid-guide.md' -EmitJson -NoFailOnIssues | ConvertFrom-Json
            $contractCheck = $result.checks | Where-Object { $_.name -eq 'powershell-instruction-contract' }

            $contractCheck.passed | Should -Be $false
            $contractCheck.messages[0] | Should -Match 'Missing finally block\.'
        }
        finally {
            Pop-Location
        }
    }
}