Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'workflow-preflight.ps1' {
    BeforeAll {
        $scriptPath = Join-Path $PSScriptRoot '..\workflow-preflight.ps1'
    }

    It 'fails on PowerShell syntax errors in changed scripts' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\scripts' -Force | Out-Null
            Set-Content -Path '.\scripts\broken.ps1' -Value @(
                'function Invoke-Test {'
                '    if ($true) {'
                '        Write-Host "oops"'
            )

            $result = & $scriptPath -Paths 'scripts/broken.ps1' -EmitJson -NoFailOnIssues | ConvertFrom-Json
            $syntaxCheck = $result.checks | Where-Object { $_.name -eq 'powershell-syntax-parse' }

            $syntaxCheck.passed | Should -Be $false
            $syntaxCheck.messages[0] | Should -Match 'scripts/broken.ps1'
        }
        finally {
            Pop-Location
        }
    }

    It 'routes dotnet build only for backend C# changes' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\Martous\WizardSession\Services' -Force | Out-Null
            Set-Content -Path '.\Martous\WizardSession\Services\Sample.cs' -Value @(
                'namespace Martous.WizardSession.Services;'
                'public class Sample { }'
            )

            $global:DotnetArgs = $null
            function global:dotnet {
                param([Parameter(ValueFromRemainingArguments = $true)] $Args)
                $global:DotnetArgs = @($Args)
                $global:LASTEXITCODE = 0
            }

            $result = & $scriptPath -Paths 'Martous/WizardSession/Services/Sample.cs' -EmitJson -NoFailOnIssues | ConvertFrom-Json
            $buildCheck = $result.checks | Where-Object { $_.name -eq 'dotnet-build-targeted' }

            $buildCheck.passed | Should -Be $true
            $global:DotnetArgs[0] | Should -Be 'build'
            $global:DotnetArgs[1] | Should -Be 'Martous/Martous.csproj'
        }
        finally {
            Remove-Item function:\dotnet -ErrorAction SilentlyContinue
            Remove-Variable DotnetArgs -Scope Global -ErrorAction SilentlyContinue
            Pop-Location
        }
    }

    It 'routes frontend lint only for changed frontend files' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\martous-front\node_modules' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\components' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\tests\steps' -Force | Out-Null
            Set-Content -Path '.\martous-front\src\wizard\components\Panel.tsx' -Value @(
                'export function Panel() {'
                '  return null;'
                '}'
            )
            Set-Content -Path '.\martous-front\src\wizard\tests\wizard.feature' -Value @(
                'Feature: Wizard'
            )
            Set-Content -Path '.\martous-front\src\wizard\tests\steps\wizard.steps.ts' -Value @(
                "Then('wizard lint should pass', function () {})"
            )

            $global:NpmArgs = $null
            function global:npm {
                param([Parameter(ValueFromRemainingArguments = $true)] $Args)
                $global:NpmArgs = @($Args)
                $global:LASTEXITCODE = 0
            }

            $result = & $scriptPath -Paths 'martous-front/src/wizard/components/Panel.tsx' -EmitJson -NoFailOnIssues | ConvertFrom-Json
            $lintCheck = $result.checks | Where-Object { $_.name -eq 'frontend-lint-targeted' }

            $lintCheck.passed | Should -Be $true
            $global:NpmArgs[0] | Should -Be 'run'
            $global:NpmArgs[1] | Should -Be 'lint'
            $global:NpmArgs[3] | Should -Be 'src/wizard/components/Panel.tsx'
        }
        finally {
            Remove-Item function:\npm -ErrorAction SilentlyContinue
            Remove-Variable NpmArgs -Scope Global -ErrorAction SilentlyContinue
            Pop-Location
        }
    }

    It 'routes python syntax compile for changed python files' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\Wave2Vec' -Force | Out-Null
            Set-Content -Path '.\Wave2Vec\module.py' -Value @(
                'def run():'
                '    return 1'
            )

            $global:PythonArgs = $null
            function global:python {
                param([Parameter(ValueFromRemainingArguments = $true)] $Args)
                $global:PythonArgs = @($Args)
                $global:LASTEXITCODE = 0
            }

            $result = & $scriptPath -Paths 'Wave2Vec/module.py' -EmitJson -NoFailOnIssues | ConvertFrom-Json
            $pythonCheck = $result.checks | Where-Object { $_.name -eq 'python-syntax-compile' }

            $pythonCheck.passed | Should -Be $true
            $global:PythonArgs[0] | Should -Be '-m'
            $global:PythonArgs[1] | Should -Be 'py_compile'
        }
        finally {
            Remove-Item function:\python -ErrorAction SilentlyContinue
            Remove-Variable PythonArgs -Scope Global -ErrorAction SilentlyContinue
            Pop-Location
        }
    }
}