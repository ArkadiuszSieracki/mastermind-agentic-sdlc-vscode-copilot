Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'RAG workflow knowledge nodes' {
    BeforeAll {
        $buildScriptPath = 'c:\Repos\MartousHome\.github\agents\build-rag-graph.ps1'
        $artifactPathsSource = 'c:\Repos\MartousHome\.mastermind\config\artifact-paths.json'
        $projectPathsSource = 'c:\Repos\MartousHome\.mastermind\project-paths.json'
    }

    BeforeEach {
        $configDir = Join-Path $TestDrive '.mastermind\config'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        Copy-Item -Path $artifactPathsSource -Destination (Join-Path $configDir 'artifact-paths.json') -Force
        Copy-Item -Path $projectPathsSource -Destination (Join-Path $TestDrive '.mastermind\project-paths.json') -Force
    }

    It 'build-rag-graph includes change_set test_signal incident ownership and trend nodes' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\tests' -Force | Out-Null
            Set-Content -Path '.\martous-front\src\wizard\tests\wizard.feature' -Value @(
                'Feature: Wizard flow',
                'Scenario: happy path'
            )

            Set-Content -Path '.\.mastermind\workflow-metrics-log.csv' -Value @(
                'date,iteration_id,domain,completed_tasks,rework_loops,failed_validations,blocked_tasks,user_clarification_turns,behavior_correction_events,all_user_turns_in_iteration,wfi,uca,tasks_completed_without_reopen,fpy,passed_validation_runs,all_validation_runs,vpr,premium_tokens_total,premium_tokens_month_to_date,monthly_premium_token_budget,avg_premium_tokens_per_iteration,pti,ptb,premium_requests_used,monthly_premium_requests_budget,prb,preflight_checks_passed,preflight_checks_total,pfr,skills_used_total,skills_rejected_total,srr,skills_usage_map,skills_rejected_map,skill_rejection_notes,mtcr,main_friction_driver,next_improvement',
                '2026-04-10,it-k1,wizard,1,1,1,0,0,0,1,100.00%,0.00%,1,100.00%,0,1,0.00%,0,0,NA,NA,0.00,NA,0,NA,NA,1,1,100.00%,0,0,0.00%,component-purity:1,NA,NA,NA,react-compiler-ref-taint,split ui model'
            )

            Set-Content -Path '.\.mastermind\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-10,it-k1,wizard,"WFI 100.00% | VPR 0.00%",100.00%,0.00%,100.00%,100.00%,0.00%,NA,react-compiler-ref-taint,split ui model'
            )

            New-Item -ItemType Directory -Path '.\.mastermind\decisions' -Force | Out-Null
            Set-Content -Path '.\.mastermind\decisions\bdd-mandatory.json' -Value (@{
                id = 'bdd-mandatory'; title = 'BDD mandatory'; summary = 'All changes require BDD tests'
                domain = 'general'; status = 'accepted'; date = '2026-01-01'; tags = @('bdd')
                features = @(); files = @()
            } | ConvertTo-Json)

            & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' -AllowAutomaticFullRebuild | Out-Null
            $graph = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json

            @($graph.nodes | Where-Object { $_.type -eq 'change_set' }).Count | Should -BeGreaterThan 0
            @($graph.nodes | Where-Object { $_.type -eq 'test_signal' }).Count | Should -BeGreaterThan 0
            @($graph.nodes | Where-Object { $_.type -eq 'incident' }).Count | Should -BeGreaterThan 0
            @($graph.nodes | Where-Object { $_.type -eq 'ownership_profile' }).Count | Should -BeGreaterThan 0
            @($graph.nodes | Where-Object { $_.type -eq 'trend_snapshot' }).Count | Should -BeGreaterThan 0

            @($graph.edges | Where-Object { $_.relation -eq 'has_change_set' }).Count | Should -BeGreaterThan 0
            @($graph.edges | Where-Object { $_.relation -eq 'has_test_signal' }).Count | Should -BeGreaterThan 0
            @($graph.edges | Where-Object { $_.relation -eq 'had_incident' }).Count | Should -BeGreaterThan 0
            @($graph.edges | Where-Object { $_.relation -eq 'recommends_skill' }).Count | Should -BeGreaterThan 0
            @($graph.edges | Where-Object { $_.relation -eq 'trend_for_domain' }).Count | Should -BeGreaterThan 0
            @($graph.edges | Where-Object { $_.relation -eq 'related_to_decision' }).Count | Should -BeGreaterThan 0
        }
        finally {
            Pop-Location
        }
    }
}
