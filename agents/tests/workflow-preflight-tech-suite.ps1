Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'workflow-preflight.ps1 technology guards' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'workflow-preflight.test-support.ps1')
    }

    It 'yellow does not fail complexity-thresholds' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.mastermind\skills\sample-skill' -Force | Out-Null
            $skillLines = @('# Sample skill fixture') + @(1..119 | ForEach-Object { "Content line $_" }) + @(1..80 | ForEach-Object { '' })
            Set-Content -Path '.\.mastermind\skills\sample-skill\SKILL.md' -Value $skillLines

            $result = Invoke-WorkflowPreflightJson -Paths '.mastermind/skills/sample-skill/SKILL.md' -NoFailOnIssues
            $complexityCheck = @($result.checks | Where-Object { $_.name -eq 'complexity-thresholds' })

            @($complexityCheck).Count | Should -Be 1
            $complexityCheck[0].passed | Should -Be $true
            (@($complexityCheck[0].messages) -join ' ') | Should -Match 'YELLOW'
        }
        finally {
            Pop-Location
        }
    }

    It 'red fails complexity-thresholds' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.mastermind\agents' -Force | Out-Null
            $agentLines = @('# Sample agent fixture') + @(1..170 | ForEach-Object { "Agent line $_" })
            Set-Content -Path '.\.mastermind\agents\large-red.agent.md' -Value $agentLines

            $result = Invoke-WorkflowPreflightJson -Paths '.mastermind/agents/large-red.agent.md' -NoFailOnIssues
            $complexityCheck = @($result.checks | Where-Object { $_.name -eq 'complexity-thresholds' })

            @($complexityCheck).Count | Should -Be 1
            $complexityCheck[0].passed | Should -Be $false
            (@($complexityCheck[0].messages) -join ' ') | Should -Match 'RED'
        }
        finally {
            Pop-Location
        }
    }

    It 'core-skills-language passes when skill has no Polish characters' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\skills\test-skill' -Force | Out-Null
            Set-Content -Path '.\.github\skills\test-skill\SKILL.md' -Value @('# Test Skill', 'This skill is fully in English.', 'No Polish characters here.')

            $result = Invoke-WorkflowPreflightJson -Paths '.github/skills/test-skill/SKILL.md' -NoFailOnIssues
            $langCheck = @($result.checks | Where-Object { $_.name -eq 'core-skills-language' })

            @($langCheck).Count | Should -Be 1
            $langCheck[0].passed | Should -Be $true
        }
        finally {
            Pop-Location
        }
    }

    It 'core-skills-language fails when skill contains Polish diacritics' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\skills\polish-skill' -Force | Out-Null
            Set-Content -Path '.\.github\skills\polish-skill\SKILL.md' -Value @('# Polish Skill', 'To jest przykladowa tresc po polsku.', 'Zawiera polskie znaki: ą, ę, ó, ś, ź, ż, ń, ć, ł.') -Encoding UTF8

            $result = Invoke-WorkflowPreflightJson -Paths '.github/skills/polish-skill/SKILL.md' -NoFailOnIssues
            $langCheck = @($result.checks | Where-Object { $_.name -eq 'core-skills-language' })

            @($langCheck).Count | Should -Be 1
            $langCheck[0].passed | Should -Be $false
            (@($langCheck[0].messages) -join ' ') | Should -Match 'Polish characters'
        }
        finally {
            Pop-Location
        }
    }
}