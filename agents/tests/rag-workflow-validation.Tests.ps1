Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'RAG workflow validation coverage' {
    BeforeAll {
        $buildScriptPath = 'c:\Repos\MartousHome\.github\agents\build-rag-graph.ps1'
        $validateRagScriptPath = 'c:\Repos\MartousHome\.github\agents\validate-rag-graph.ps1'
        $artifactPathsSource = 'c:\Repos\MartousHome\.mastermind\config\artifact-paths.json'
    }

    BeforeEach {
        $configDir = Join-Path $TestDrive '.mastermind\config'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        Copy-Item -Path $artifactPathsSource -Destination (Join-Path $configDir 'artifact-paths.json') -Force
    }

    It 'validate-rag-graph detects stale hash entries' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\components' -Force | Out-Null
            Set-Content -Path '.\martous-front\src\wizard\components\Panel.ts' -Value 'export const panel = true;'
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"file:martous-front/src/wizard/components/Panel.ts","type":"code_file","title":"Panel","text":"","domain":"wizard","path":"martous-front/src/wizard/components/Panel.ts","tags":["code"],"metadata":{"hash":"ffff"}}'
            )

            $validation = & $validateRagScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -EmitJson | ConvertFrom-Json

            $validation.stale_count | Should -Be 1
            $validation.stale_nodes[0].reason | Should -Be 'hash-mismatch'
        }
        finally {
            Pop-Location
        }
    }

    It 'validate-rag-graph detects path-like domain entries' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\Martous\Controllers' -Force | Out-Null
            Set-Content -Path '.\Martous\Controllers\AudioController.cs' -Value 'public class AudioController {}'
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"file:Martous/Controllers/AudioController.cs","type":"code_file","title":"AudioController","text":"","domain":"martous/controllers/audiocontroller.cs","path":"Martous/Controllers/AudioController.cs","tags":["code"],"metadata":{"hash":"ffff"}}'
            )

            $validation = & $validateRagScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -EmitJson | ConvertFrom-Json

            $validation.path_like_domain_count | Should -Be 1
            $validation.path_like_domain_nodes[0].id | Should -Be 'file:Martous/Controllers/AudioController.cs'
        }
        finally {
            Pop-Location
        }
    }

    It 'validate-rag-graph fail-fast throws on path-like domain entries' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\Martous\Controllers' -Force | Out-Null
            Set-Content -Path '.\Martous\Controllers\AudioController.cs' -Value 'public class AudioController {}'
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"file:Martous/Controllers/AudioController.cs","type":"code_file","title":"AudioController","text":"","domain":"martous/controllers/audiocontroller.cs","path":"Martous/Controllers/AudioController.cs","tags":["code"],"metadata":{"hash":"ffff"}}'
            )

            { & $validateRagScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -FailOnPathLikeDomain | Out-Null } | Should -Throw
        }
        finally {
            Pop-Location
        }
    }

    It 'build-rag-graph ingests detailed chat turns from workflow chat log' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.mastermind\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-10,it-chat,wizard,"summary",0.00%,100.00%,100.00%,100.00%,0.00%,NA,none,next'
            )
            Set-Content -Path '.\.mastermind\workflow-metrics-log.csv' -Value @(
                'date,iteration_id,domain,completed_tasks,rework_loops,failed_validations,blocked_tasks,user_clarification_turns,behavior_correction_events,all_user_turns_in_iteration,wfi,uca,tasks_completed_without_reopen,fpy,passed_validation_runs,all_validation_runs,vpr,premium_tokens_total,premium_tokens_month_to_date,monthly_premium_token_budget,avg_premium_tokens_per_iteration,pti,ptb,premium_requests_used,monthly_premium_requests_budget,prb,preflight_checks_passed,preflight_checks_total,pfr,skills_used_total,skills_rejected_total,srr,skills_usage_map,skills_rejected_map,skill_rejection_notes,mtcr,main_friction_driver,next_improvement',
                '2026-04-10,it-chat,wizard,1,0,0,0,0,0,1,0.00%,0.00%,1,100.00%,1,1,100.00%,0,0,NA,NA,0.00,NA,0,NA,NA,1,1,100.00%,0,0,0.00%,NA,NA,NA,NA,none,next'
            )
            Set-Content -Path '.\.mastermind\workflow-chat-log.jsonl' -Value @(
                '{"timestamp":"2026-04-10T10:00:00","iteration_id":"it-chat","domain":"wizard","role":"user","turn_index":1,"message":"analiza"}',
                '{"timestamp":"2026-04-10T10:00:05","iteration_id":"it-chat","domain":"wizard","role":"assistant","turn_index":2,"message":"implementacja"}'
            )

            & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' | Out-Null
            $graph = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json

            @($graph.nodes | Where-Object { $_.type -eq 'conversation_turn' }).Count | Should -Be 2
            @($graph.edges | Where-Object { $_.relation -eq 'has_turn' }).Count | Should -BeGreaterThan 0
        }
        finally {
            Pop-Location
        }
    }

    It 'build-rag-graph creates requirement_capture nodes when requirement-capture log exists' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.mastermind\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-11,it-req,wizard,"summary",0.00%,100.00%,100.00%,100.00%,0.00%,NA,none,next'
            )
            Set-Content -Path '.\.mastermind\workflow-metrics-log.csv' -Value @(
                'date,iteration_id,domain,completed_tasks,rework_loops,failed_validations,blocked_tasks,user_clarification_turns,behavior_correction_events,all_user_turns_in_iteration,wfi,uca,tasks_completed_without_reopen,fpy,passed_validation_runs,all_validation_runs,vpr,premium_tokens_total,premium_tokens_month_to_date,monthly_premium_token_budget,avg_premium_tokens_per_iteration,pti,ptb,premium_requests_used,monthly_premium_requests_budget,prb,preflight_checks_passed,preflight_checks_total,pfr,skills_used_total,skills_rejected_total,srr,skills_usage_map,skills_rejected_map,skill_rejection_notes,mtcr,main_friction_driver,next_improvement',
                '2026-04-11,it-req,wizard,1,0,0,0,0,0,1,0.00%,0.00%,1,100.00%,1,1,100.00%,0,0,NA,NA,0.00,NA,0,NA,NA,1,1,100.00%,0,0,0.00%,NA,NA,NA,NA,none,next'
            )
            Set-Content -Path '.\.mastermind\requirement-capture.jsonl' -Value @(
                '{"timestamp":"2026-04-11T10:00:00Z","iteration_id":"it-req","domain":"wizard","acceptance_marker":"accepted","normalized_prompt":"Dodaj walidacje formularza"}'
            )

            & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' | Out-Null
            $graph = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json

            @($graph.nodes | Where-Object { $_.type -eq 'requirement_capture' }).Count | Should -BeGreaterThan 0
            @($graph.edges | Where-Object { $_.relation -eq 'has_requirement_capture' }).Count | Should -BeGreaterThan 0
        }
        finally {
            Pop-Location
        }
    }

    It 'build-rag-graph creates script_execution nodes when powershell execution history exists' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.mastermind\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-11,it-ps,wizard,"summary",0.00%,100.00%,100.00%,100.00%,0.00%,NA,none,next'
            )
            Set-Content -Path '.\.mastermind\workflow-metrics-log.csv' -Value @(
                'date,iteration_id,domain,completed_tasks,rework_loops,failed_validations,blocked_tasks,user_clarification_turns,behavior_correction_events,all_user_turns_in_iteration,wfi,uca,tasks_completed_without_reopen,fpy,passed_validation_runs,all_validation_runs,vpr,premium_tokens_total,premium_tokens_month_to_date,monthly_premium_token_budget,avg_premium_tokens_per_iteration,pti,ptb,premium_requests_used,monthly_premium_requests_budget,prb,preflight_checks_passed,preflight_checks_total,pfr,skills_used_total,skills_rejected_total,srr,skills_usage_map,skills_rejected_map,skill_rejection_notes,mtcr,main_friction_driver,next_improvement',
                '2026-04-11,it-ps,wizard,1,0,0,0,0,0,1,0.00%,0.00%,1,100.00%,1,1,100.00%,0,0,NA,NA,0.00,NA,0,NA,NA,1,1,100.00%,0,0,0.00%,NA,NA,NA,NA,none,next'
            )
            Set-Content -Path '.\.mastermind\powershell-execution-history.jsonl' -Value @(
                '{"timestamp":"2026-04-11T11:00:00Z","lambda_name":"workflow-it-ps-finalize","mode":"detached","status":"pass","succeeded":true,"duration_ms":123,"error_type":"","instruction_hash":"abc123"}'
            )

            & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' | Out-Null
            $graph = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json

            @($graph.nodes | Where-Object { $_.type -eq 'script_execution' }).Count | Should -BeGreaterThan 0
        }
        finally {
            Pop-Location
        }
    }

    It 'build-rag-graph links iteration to script_execution using explicit iteration_id from history' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.mastermind\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-13,it-link,wizard,"summary",0.00%,100.00%,100.00%,100.00%,0.00%,NA,none,next'
            )
            Set-Content -Path '.\.mastermind\workflow-metrics-log.csv' -Value @(
                'date,iteration_id,domain,completed_tasks,rework_loops,failed_validations,blocked_tasks,user_clarification_turns,behavior_correction_events,all_user_turns_in_iteration,wfi,uca,tasks_completed_without_reopen,fpy,passed_validation_runs,all_validation_runs,vpr,premium_tokens_total,premium_tokens_month_to_date,monthly_premium_token_budget,avg_premium_tokens_per_iteration,pti,ptb,premium_requests_used,monthly_premium_requests_budget,prb,preflight_checks_passed,preflight_checks_total,pfr,skills_used_total,skills_rejected_total,srr,skills_usage_map,skills_rejected_map,skill_rejection_notes,mtcr,main_friction_driver,next_improvement',
                '2026-04-13,it-link,wizard,1,0,0,0,0,0,1,0.00%,0.00%,1,100.00%,1,1,100.00%,0,0,NA,NA,0.00,NA,0,NA,NA,1,1,100.00%,0,0,0.00%,NA,NA,NA,NA,none,next'
            )
            Set-Content -Path '.\.mastermind\requirement-capture.jsonl' -Value @(
                '{"timestamp":"2026-04-13T10:00:00Z","iteration_id":"it-link","domain":"wizard","capture_id":"req-1","normalized_prompt":"Dodaj testy regresyjne"}'
            )
            Set-Content -Path '.\.mastermind\powershell-execution-history.jsonl' -Value @(
                '{"timestamp":"2026-04-13T10:01:00Z","iteration_id":"it-link","domain":"wizard","lambda_name":"workflow-finalize","mode":"detached","status":"pass","succeeded":true,"duration_ms":321,"error_type":"","instruction_hash":"abc123"}'
            )

            & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' | Out-Null
            $graph = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json

            @($graph.nodes | Where-Object { $_.type -eq 'requirement_capture' }).Count | Should -BeGreaterThan 0
            @($graph.nodes | Where-Object { $_.type -eq 'script_execution' }).Count | Should -BeGreaterThan 0
            @($graph.edges | Where-Object { $_.from -eq 'iteration:it-link' -and $_.relation -eq 'has_script_execution' }).Count | Should -Be 1
        }
        finally {
            Pop-Location
        }
    }

    It 'build-rag-graph does not fail when requirement and powershell history logs are missing' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.mastermind\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-12,it-missing,general,"summary",0.00%,100.00%,100.00%,100.00%,0.00%,NA,none,next'
            )
            Set-Content -Path '.\.mastermind\workflow-metrics-log.csv' -Value @(
                'date,iteration_id,domain,completed_tasks,rework_loops,failed_validations,blocked_tasks,user_clarification_turns,behavior_correction_events,all_user_turns_in_iteration,wfi,uca,tasks_completed_without_reopen,fpy,passed_validation_runs,all_validation_runs,vpr,premium_tokens_total,premium_tokens_month_to_date,monthly_premium_token_budget,avg_premium_tokens_per_iteration,pti,ptb,premium_requests_used,monthly_premium_requests_budget,prb,preflight_checks_passed,preflight_checks_total,pfr,skills_used_total,skills_rejected_total,srr,skills_usage_map,skills_rejected_map,skill_rejection_notes,mtcr,main_friction_driver,next_improvement',
                '2026-04-12,it-missing,general,1,0,0,0,0,0,1,0.00%,0.00%,1,100.00%,1,1,100.00%,0,0,NA,NA,0.00,NA,0,NA,NA,1,1,100.00%,0,0,0.00%,NA,NA,NA,NA,none,next'
            )

            { & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' | Out-Null } | Should -Not -Throw
            Test-Path '.\.mastermind\graph.json' | Should -Be $true
        }
        finally {
            Pop-Location
        }
    }
}
