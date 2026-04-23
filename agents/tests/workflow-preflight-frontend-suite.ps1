Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'workflow-preflight.ps1 frontend style and i18n guards' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'workflow-preflight.test-support.ps1')
    }

    It 'fails on sx usage in frontend files' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\components' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\tests\steps' -Force | Out-Null
            Set-Content -Path '.\martous-front\src\wizard\tests\wizard.feature' -Value @('Feature: Wizard')
            Set-Content -Path '.\martous-front\src\wizard\tests\steps\wizard.steps.ts' -Value @("Then('wizard style should pass', function () {})")
            Set-Content -Path '.\martous-front\src\wizard\components\StyledPanel.tsx' -Value @('export function StyledPanel() {', '  return <Box sx={{ mt: 2 }} />;', '}')

            $result = Invoke-WorkflowPreflightJson -Paths 'martous-front/src/wizard/components/StyledPanel.tsx' -NoFailOnIssues
            $sxCheck = $result.checks | Where-Object { $_.name -eq 'style-guard-no-sx' }

            $sxCheck.passed | Should -Be $false
        }
        finally {
            Pop-Location
        }
    }

    It 'fails on i18n fallback strings in frontend files' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\components' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\tests\steps' -Force | Out-Null
            Set-Content -Path '.\martous-front\src\wizard\tests\wizard.feature' -Value @('Feature: Wizard')
            Set-Content -Path '.\martous-front\src\wizard\tests\steps\wizard.steps.ts' -Value @("Then('wizard i18n should pass', function () {})")
            Set-Content -Path '.\martous-front\src\wizard\components\I18nPanel.tsx' -Value @('export function I18nPanel() {', "  return <span>{t('wizard.someKey', 'Fallback text')}</span>;", '}')

            $result = Invoke-WorkflowPreflightJson -Paths 'martous-front/src/wizard/components/I18nPanel.tsx' -NoFailOnIssues
            $i18nCheck = $result.checks | Where-Object { $_.name -eq 'i18n-guard-no-fallback-strings' }

            $i18nCheck.passed | Should -Be $false
            $i18nCheck.messages[0] | Should -Match 'i18n fallback string usage'
        }
        finally {
            Pop-Location
        }
    }
}