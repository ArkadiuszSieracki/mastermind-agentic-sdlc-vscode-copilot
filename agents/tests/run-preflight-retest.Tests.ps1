Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'run-preflight-retest Invoke-WorkerRun Pester path selection' {
    BeforeAll {
        function New-InvokePesterCommandMock {
            param(
                [string[]]$ParameterNames
            )

            $parameters = @{}
            foreach ($name in @($ParameterNames)) {
                $parameters[$name] = [pscustomobject]@{ Name = $name }
            }

            return [pscustomobject]@{
                Parameters = $parameters
                Module = [pscustomobject]@{
                    Version = [Version]'5.0.0'
                }
            }
        }

        $scriptUnderTest = Join-Path $PSScriptRoot '..\run-preflight-retest.ps1'

        Mock Get-Command { $null } -ParameterFilter { $Name -eq 'pwsh' }
        Mock Test-Path { $true }

        . $scriptUnderTest -Mode detached | Out-Null
    }

    It 'uses Invoke-Pester -Configuration when command exposes only Configuration parameter' {
        Mock Start-Transcript { }
        Mock Stop-Transcript { }
        Mock Test-Path { $true }
        Mock Push-Location { }
        Mock Pop-Location { }
        Mock Get-Module { $null }
        Mock Get-Command {
            New-InvokePesterCommandMock -ParameterNames @('Configuration')
        } -ParameterFilter { $Name -eq 'Invoke-Pester' }
        Mock Invoke-Pester {
            return [pscustomobject]@{ FailedCount = 0 }
        }

        $resultPath = Join-Path $TestDrive 'result-config.json'
        $logPath = Join-Path $TestDrive 'log-config.txt'
        $result = Invoke-WorkerRun -WorkerLogPath $logPath -WorkerResultPath $resultPath

    Should -Invoke Invoke-Pester -Times 5 -ParameterFilter { $null -ne $Configuration }
        $result.status | Should -Be 'pass'
        $result.succeeded | Should -Be $true
    }

    It 'uses Invoke-Pester -Path when command exposes Path and Show parameters' {
        Mock Start-Transcript { }
        Mock Stop-Transcript { }
        Mock Test-Path { $true }
        Mock Push-Location { }
        Mock Pop-Location { }
        Mock Get-Module { $null }
        Mock Get-Command {
            New-InvokePesterCommandMock -ParameterNames @('Path', 'Show')
        } -ParameterFilter { $Name -eq 'Invoke-Pester' }
        Mock Invoke-Pester {
            return [pscustomobject]@{ FailedCount = 0 }
        }

        $resultPath = Join-Path $TestDrive 'result-path.json'
        $logPath = Join-Path $TestDrive 'log-path.txt'
        $result = Invoke-WorkerRun -WorkerLogPath $logPath -WorkerResultPath $resultPath

            Should -Invoke Invoke-Pester -Times 5 -ParameterFilter { $null -ne $Path }
        $result.status | Should -Be 'pass'
        $result.succeeded | Should -Be $true
    }

    It 'uses plain Invoke-Pester call when command exposes no Configuration/Path/Show parameters' {
        Mock Start-Transcript { }
        Mock Stop-Transcript { }
        Mock Test-Path { $true }
        Mock Push-Location { }
        Mock Pop-Location { }
        Mock Get-Module { $null }
        Mock Get-Command {
            New-InvokePesterCommandMock -ParameterNames @('Output')
        } -ParameterFilter { $Name -eq 'Invoke-Pester' }
        Mock Invoke-Pester { }

        $resultPath = Join-Path $TestDrive 'result-plain.json'
        $logPath = Join-Path $TestDrive 'log-plain.txt'
        $result = Invoke-WorkerRun -WorkerLogPath $logPath -WorkerResultPath $resultPath

            Should -Invoke Invoke-Pester -Times 5
            Should -Invoke Invoke-Pester -Times 0 -Exactly -ParameterFilter { $null -ne $Configuration }
            Should -Invoke Invoke-Pester -Times 0 -Exactly -ParameterFilter { $PSBoundParameters.ContainsKey('Path') }
        $result.status | Should -Be 'pass'
        $result.succeeded | Should -Be $true
    }
}