Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'workflow-preflight.ps1 BDD and frontend guards' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'workflow-preflight.test-support.ps1')
    }

    It 'passes for a small frontend file when feature tests exist in the domain' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\components' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\tests\steps' -Force | Out-Null
            Initialize-WorkflowPreflightContractArtifacts -WorkflowFsmJson (New-WorkflowFsmJson)
            Set-Content -Path '.\martous-front\src\wizard\components\SmallPanel.tsx' -Value @('export function SmallPanel() {', '  return null;', '}')
            Set-Content -Path '.\martous-front\src\wizard\tests\wizard-small.feature' -Value @('Feature: Wizard small', '', '  Scenario: render', '    Then wizard small should pass')
            Set-Content -Path '.\martous-front\src\wizard\tests\steps\wizard-small.steps.ts' -Value @("Then('wizard small should pass', function () {})")

            $result = Invoke-WorkflowPreflightJson -Paths 'martous-front/src/wizard/components/SmallPanel.tsx'
            $result.failed_checks | Should -Be 0
        }
        finally {
            Pop-Location
        }
    }

    It 'fails when duplicate step definitions exist' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\components' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\tests\steps' -Force | Out-Null
            Set-Content -Path '.\martous-front\src\wizard\components\Panel.tsx' -Value @('export function Panel() {', '  return null;', '}')
            Set-Content -Path '.\martous-front\src\wizard\tests\wizard.feature' -Value @('Feature: Wizard')
            Set-Content -Path '.\martous-front\src\wizard\tests\steps\one.steps.ts' -Value @("Given('duplicate wizard step', function () {})")
            Set-Content -Path '.\martous-front\src\wizard\tests\steps\two.steps.ts' -Value @("Given('duplicate wizard step', function () {})")

            $result = Invoke-WorkflowPreflightJson -Paths 'martous-front/src/wizard/components/Panel.tsx' -NoFailOnIssues
            $duplicateCheck = $result.checks | Where-Object { $_.name -eq 'bdd-duplicate-step-definitions' }

            $duplicateCheck.passed | Should -Be $false
            $duplicateCheck.messages[0] | Should -Match 'Duplicate step'
        }
        finally {
            Pop-Location
        }
    }

    It 'fails when step definitions keep state in module world object' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\components' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\tests\steps' -Force | Out-Null
            Set-Content -Path '.\martous-front\src\wizard\components\Panel.tsx' -Value @('export function Panel() {', '  return null;', '}')
            Set-Content -Path '.\martous-front\src\wizard\tests\wizard.feature' -Value @('Feature: Wizard')
            Set-Content -Path '.\martous-front\src\wizard\tests\steps\world.steps.ts' -Value @('const world = {}', "Then('wizard world should fail', function () {})")

            $result = Invoke-WorkflowPreflightJson -Paths 'martous-front/src/wizard/components/Panel.tsx' -NoFailOnIssues
            $worldCheck = $result.checks | Where-Object { $_.name -eq 'bdd-world-state-in-context-only' }

            $worldCheck.passed | Should -Be $false
            $worldCheck.messages[0] | Should -Match 'module world state usage'
        }
        finally {
            Pop-Location
        }
    }

    It 'fails on generic step phrases in step definitions' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\components' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\tests\steps' -Force | Out-Null
            Set-Content -Path '.\martous-front\src\wizard\tests\wizard.feature' -Value @('Feature: Wizard')
            Set-Content -Path '.\martous-front\src\wizard\components\Panel.tsx' -Value @('export function Panel() {', '  return null;', '}')
            Set-Content -Path '.\martous-front\src\wizard\tests\steps\generic.steps.ts' -Value @("When('I save the form', function () {})")

            $result = Invoke-WorkflowPreflightJson -Paths 'martous-front/src/wizard/components/Panel.tsx' -NoFailOnIssues
            $genericCheck = $result.checks | Where-Object { $_.name -eq 'bdd-no-generic-step-phrases' }

            $genericCheck.passed | Should -Be $false
            $genericCheck.messages[0] | Should -Match 'generic step phrase usage'
        }
        finally {
            Pop-Location
        }
    }
}