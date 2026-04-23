Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'workflow-preflight file-size guard' {
    BeforeAll {
        $scriptPath = 'c:\Repos\MartousHome\.github\agents\workflow-preflight.ps1'
    }

    It 'fails when frontend file exceeds 200 physical lines' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\components' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\tests\steps' -Force | Out-Null
            Set-Content -Path '.\martous-front\src\wizard\tests\wizard.feature' -Value @('Feature: Wizard')
            Set-Content -Path '.\martous-front\src\wizard\tests\steps\wizard.steps.ts' -Value @(
                "Then('wizard size should pass', function () {})"
            )

            $content = New-Object System.Collections.Generic.List[string]
            for ($i = 0; $i -lt 203; $i++) {
                $content.Add('')
            }
            Set-Content -Path '.\martous-front\src\wizard\components\LargePanel.tsx' -Value $content

            $result = & $scriptPath -Paths 'martous-front/src/wizard/components/LargePanel.tsx' -EmitJson -NoFailOnIssues | ConvertFrom-Json
            $sizeCheck = $result.checks | Where-Object { $_.name -eq 'file-size-under-200-lines' }

            $sizeCheck.passed | Should -Be $false
            $sizeCheck.messages[0] | Should -Match '203'
        }
        finally {
            Pop-Location
        }
    }

    It 'fails when backend file exceeds 200 physical lines' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\Martous\domains\sample' -Force | Out-Null

            $content = New-Object System.Collections.Generic.List[string]
            for ($i = 0; $i -lt 201; $i++) {
                $content.Add('// filler')
            }
            Set-Content -Path '.\Martous\domains\sample\OversizedService.cs' -Value $content

            $result = & $scriptPath -Paths 'Martous/domains/sample/OversizedService.cs' -EmitJson -NoFailOnIssues | ConvertFrom-Json
            $sizeCheck = $result.checks | Where-Object { $_.name -eq 'file-size-under-200-lines' }

            $sizeCheck.passed | Should -Be $false
            $sizeCheck.messages[0] | Should -Match 'Martous/domains/sample/OversizedService.cs'
        }
        finally {
            Pop-Location
        }
    }

    It 'fails when training python file exceeds 200 physical lines' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\Wave2Vec' -Force | Out-Null

            $content = New-Object System.Collections.Generic.List[string]
            for ($i = 0; $i -lt 204; $i++) {
                $content.Add('# filler')
            }
            Set-Content -Path '.\Wave2Vec\oversized_train.py' -Value $content

            $result = & $scriptPath -Paths 'Wave2Vec/oversized_train.py' -EmitJson -NoFailOnIssues | ConvertFrom-Json
            $sizeCheck = $result.checks | Where-Object { $_.name -eq 'file-size-under-200-lines' }

            $sizeCheck.passed | Should -Be $false
            $sizeCheck.messages[0] | Should -Match 'Wave2Vec/oversized_train.py'
        }
        finally {
            Pop-Location
        }
    }

    It 'fails when workflow script exceeds 200 physical lines' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents' -Force | Out-Null

            $content = New-Object System.Collections.Generic.List[string]
            for ($i = 0; $i -lt 205; $i++) {
                $content.Add('# filler')
            }
            Set-Content -Path '.\.github\agents\oversized.ps1' -Value $content

            $result = & $scriptPath -Paths '.github/agents/oversized.ps1' -EmitJson -NoFailOnIssues | ConvertFrom-Json
            $sizeCheck = $result.checks | Where-Object { $_.name -eq 'file-size-under-200-lines' }

            $sizeCheck.passed | Should -Be $false
            $sizeCheck.messages[0] | Should -Match '.github/agents/oversized.ps1'
        }
        finally {
            Pop-Location
        }
    }

    It 'passes for non-guarded path' {
        Push-Location $TestDrive
        try {
            Set-Content -Path '.\README.md' -Value @('x')

            $result = & $scriptPath -Paths 'README.md' -EmitJson -NoFailOnIssues | ConvertFrom-Json
            $sizeCheck = $result.checks | Where-Object { $_.name -eq 'file-size-under-200-lines' }

            $sizeCheck.passed | Should -Be $true
        }
        finally {
            Pop-Location
        }
    }
}
