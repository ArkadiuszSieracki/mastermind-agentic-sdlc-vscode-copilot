Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'skill preflight gate script' {
    BeforeAll {
        $scriptPath = 'c:\Repos\MartousHome\.github\agents\evaluate-skill-preflight-gate.ps1'
    }

    It 'throws when IterationId is missing' {
        { & $scriptPath -Date '2026-04-16' -Domain 'general' -MainFrictionDriver 'none' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -LogPath '.mastermind/skill-preflight-gate-log.csv' } | Should -Throw '*IterationId is required*'
    }

    It 'returns warn and create-preflight-script for recurring friction with failed validations' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents' -Force | Out-Null
            Set-Content -Path '.\.github\agents\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-12,it-1,wizard,"x",10.00%,90.00%,90.00%,100.00%,0.00%,NA,pester_cli_flags,add_guard',
                '2026-04-13,it-2,wizard,"x",20.00%,80.00%,80.00%,50.00%,0.00%,NA,pester_cli_flags,add_guard'
            )

            $result = (& $scriptPath -IterationId 'it-3' -Date '2026-04-16' -Domain 'wizard' -MainFrictionDriver 'pester_cli_flags' -NextImprovement 'stabilize' -FailedValidations 2 -PreflightChecksPassed 0 -PreflightChecksTotal 2 -SummaryLogPath '.mastermind/workflow-summary-log.csv' -LogPath '.mastermind/skill-preflight-gate-log.csv' -EmitJson) | ConvertFrom-Json

            [string]$result.gate_status | Should -Be 'warn'
            [string]$result.next_action | Should -Be 'create-preflight-script'
            [bool]$result.recommend_skill | Should -Be $false
            [bool]$result.recommend_preflight | Should -Be $true
        }
        finally {
            Pop-Location
        }
    }

    It 'returns pass and none when there are no deterministic signals' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents' -Force | Out-Null
            Set-Content -Path '.\.github\agents\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-10,it-1,general,"x",0.00%,100.00%,100.00%,100.00%,0.00%,NA,none,keep'
            )

            $result = (& $scriptPath -IterationId 'it-2' -Date '2026-04-16' -Domain 'general' -MainFrictionDriver 'none' -NextImprovement 'keep' -FailedValidations 0 -PreflightChecksPassed 1 -PreflightChecksTotal 1 -SummaryLogPath '.mastermind/workflow-summary-log.csv' -LogPath '.mastermind/skill-preflight-gate-log.csv' -EmitJson) | ConvertFrom-Json

            [string]$result.gate_status | Should -Be 'pass'
            [string]$result.next_action | Should -Be 'none'
            [bool]$result.recommend_skill | Should -Be $false
            [bool]$result.recommend_preflight | Should -Be $false
        }
        finally {
            Pop-Location
        }
    }

    It 'writes CSV header once and appends rows on subsequent runs' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents' -Force | Out-Null
            Set-Content -Path '.\.github\agents\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-10,it-1,wizard,"x",10.00%,90.00%,90.00%,100.00%,0.00%,NA,pester_cli_flags,guard'
            )

            & $scriptPath -IterationId 'it-2' -Date '2026-04-16' -Domain 'wizard' -MainFrictionDriver 'pester_cli_flags' -FailedValidations 1 -SummaryLogPath '.mastermind/workflow-summary-log.csv' -LogPath '.mastermind/skill-preflight-gate-log.csv' | Out-Null
            & $scriptPath -IterationId 'it-3' -Date '2026-04-16' -Domain 'wizard' -MainFrictionDriver 'pester_cli_flags' -FailedValidations 0 -PreflightChecksPassed 1 -PreflightChecksTotal 1 -SummaryLogPath '.mastermind/workflow-summary-log.csv' -LogPath '.mastermind/skill-preflight-gate-log.csv' | Out-Null

            $lines = @(Get-Content '.\.mastermind\skill-preflight-gate-log.csv')
            $lines.Count | Should -Be 3
            ($lines[0] -split ',')[0] | Should -Be 'date'
        }
        finally {
            Pop-Location
        }
    }

    It 'returns warn and enforce-existing-skill when ps1 is touched and SkillsUsageMap is NA' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents' -Force | Out-Null
            Set-Content -Path '.\.github\agents\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-10,it-1,general,"x",0.00%,100.00%,100.00%,100.00%,0.00%,NA,none,keep'
            )

            $result = (& $scriptPath -IterationId 'it-2' -Date '2026-04-16' -Domain 'general' -MainFrictionDriver 'none' -NextImprovement 'keep' -FailedValidations 0 -PreflightChecksPassed 1 -PreflightChecksTotal 1 -TouchedPaths @('.github/agents/sample.ps1') -SkillsUsageMap 'NA' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -LogPath '.mastermind/skill-preflight-gate-log.csv' -EmitJson) | ConvertFrom-Json

            [string]$result.gate_status | Should -Be 'warn'
            [string]$result.next_action | Should -Be 'enforce-existing-skill'
            [bool]$result.powershell_guard_required | Should -Be $true
            [bool]$result.powershell_guard_passed | Should -Be $false
            [string]$result.powershell_missing_required_skills | Should -Match 'powershell-executor'
            [string]$result.powershell_missing_required_skills | Should -Match 'powershell-strict-mode'
        }
        finally {
            Pop-Location
        }
    }

    It 'passes powershell guard when required skills are present in SkillsUsageMap' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents' -Force | Out-Null
            Set-Content -Path '.\.github\agents\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-10,it-1,general,"x",0.00%,100.00%,100.00%,100.00%,0.00%,NA,none,keep'
            )

            $result = (& $scriptPath -IterationId 'it-2' -Date '2026-04-16' -Domain 'general' -MainFrictionDriver 'none' -NextImprovement 'keep' -FailedValidations 0 -PreflightChecksPassed 1 -PreflightChecksTotal 1 -TouchedPaths @('.github/agents/sample.ps1') -SkillsUsageMap 'powershell-executor:1|powershell-strict-mode:1' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -LogPath '.mastermind/skill-preflight-gate-log.csv' -EmitJson) | ConvertFrom-Json

            [bool]$result.powershell_guard_passed | Should -Be $true
            [string]$result.gate_status | Should -Be 'pass'
        }
        finally {
            Pop-Location
        }
    }

    It 'powershell guard warns when ps1 touched and skills map is NA' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents' -Force | Out-Null
            Set-Content -Path '.\.github\agents\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-10,it-1,general,"x",0.00%,100.00%,100.00%,100.00%,0.00%,NA,none,keep'
            )

            $result = (& $scriptPath -IterationId 'it-ps-warn' -Date '2026-04-16' -Domain 'general' -MainFrictionDriver 'none' -NextImprovement 'keep' -FailedValidations 0 -PreflightChecksPassed 1 -PreflightChecksTotal 1 -TouchedPaths @('.github/agents/my-script.ps1') -SkillsUsageMap 'NA' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -LogPath '.mastermind/skill-preflight-gate-log.csv' -EmitJson) | ConvertFrom-Json

            [string]$result.gate_status | Should -Be 'warn'
            [bool]$result.powershell_guard_required | Should -Be $true
            [bool]$result.powershell_guard_passed | Should -Be $false
            ([string]$result.powershell_missing_required_skills) | Should -Match 'powershell-executor'
            ([string]$result.powershell_missing_required_skills) | Should -Match 'powershell-strict-mode'
        }
        finally {
            Pop-Location
        }
    }

    It 'powershell guard passes when ps1 touched and both required skills present' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents' -Force | Out-Null
            Set-Content -Path '.\.github\agents\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-10,it-1,general,"x",0.00%,100.00%,100.00%,100.00%,0.00%,NA,none,keep'
            )

            $result = (& $scriptPath -IterationId 'it-ps-pass' -Date '2026-04-16' -Domain 'general' -MainFrictionDriver 'none' -NextImprovement 'keep' -FailedValidations 0 -PreflightChecksPassed 1 -PreflightChecksTotal 1 -TouchedPaths @('.github/agents/my-script.ps1') -SkillsUsageMap 'powershell-executor:2|powershell-strict-mode:1' -SummaryLogPath '.mastermind/workflow-summary-log.csv' -LogPath '.mastermind/skill-preflight-gate-log.csv' -EmitJson) | ConvertFrom-Json

            [bool]$result.powershell_guard_passed | Should -Be $true
            [string]$result.powershell_missing_required_skills | Should -Be 'none'
        }
        finally {
            Pop-Location
        }
    }
}
