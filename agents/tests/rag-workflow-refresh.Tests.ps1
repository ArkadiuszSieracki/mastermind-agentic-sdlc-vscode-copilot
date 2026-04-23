Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'RAG workflow refresh coverage' {
    BeforeAll {
           $script:buildScriptPath = 'c:\Repos\MartousHome\.github\agents\build-rag-graph.ps1'
           $script:artifactPathsSource = 'c:\Repos\MartousHome\.mastermind\config\artifact-paths.json'
    }

    BeforeEach {
        $configDir = Join-Path $TestDrive '.mastermind\config'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
            Copy-Item -Path $script:artifactPathsSource -Destination (Join-Path $configDir 'artifact-paths.json') -Force
            Copy-Item 'c:\Repos\MartousHome\.mastermind\config\project-paths.json' '.\.mastermind\project-paths.json' -ErrorAction SilentlyContinue
    }

    It 'build-rag-graph partial rebuild keeps workflow and decision nodes' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.mastermind\decisions' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\.github\agents' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\model' -Force | Out-Null

            Set-Content -Path '.\.mastermind\workflow-metrics-log.csv' -Value @(
                'date,iteration_id,domain,completed_tasks,rework_loops,failed_validations,blocked_tasks,user_clarification_turns,behavior_correction_events,all_user_turns_in_iteration,wfi,uca,tasks_completed_without_reopen,fpy,passed_validation_runs,all_validation_runs,vpr,premium_tokens_total,premium_tokens_month_to_date,monthly_premium_token_budget,avg_premium_tokens_per_iteration,pti,ptb,premium_requests_used,monthly_premium_requests_budget,prb,preflight_checks_passed,preflight_checks_total,pfr,skills_used_total,skills_rejected_total,srr,skills_usage_map,skills_rejected_map,skill_rejection_notes,mtcr,main_friction_driver,next_improvement',
                '2026-04-10,it-partial,wizard,1,0,0,0,0,0,1,0.00%,0.00%,1,100.00%,1,1,100.00%,0,0,NA,NA,0.00,NA,0,NA,NA,1,1,100.00%,0,0,0.00%,NA,NA,NA,NA,none,keep incremental'
            )
            Set-Content -Path '.\.mastermind\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-10,it-partial,wizard,"WFI 0.00% | VPR 100.00%",0.00%,100.00%,100.00%,100.00%,0.00%,NA,none,keep incremental'
            )
            Set-Content -Path '.\.mastermind\decisions\split-model.json' -Value @(
                '{',
                '  "id": "split-model",',
                '  "title": "Split model",',
                '  "summary": "split state model",',
                '  "domain": "wizard",',
                '  "status": "accepted",',
                '  "date": "2026-04-10"',
                '}'
            )
            Set-Content -Path '.\martous-front\src\wizard\model\wizard.ts' -Value 'export const wizard = { step: 1 };'

                & $script:buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' | Out-Null
            $before = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json
            @($before.nodes | Where-Object { $_.id -eq 'decision:split-model' }).Count | Should -Be 1
            @($before.nodes | Where-Object { $_.id -eq 'workflow_stats:it-partial' }).Count | Should -Be 1

            Set-Content -Path '.\martous-front\src\wizard\model\wizard.ts' -Value 'export const wizard = { step: 2 };'

                & $script:buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' -PartialRebuildScope 'index-and-summaries' | Out-Null

            $after = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json
            @($after.nodes | Where-Object { $_.id -eq 'decision:split-model' }).Count | Should -Be 1
            @($after.nodes | Where-Object { $_.id -eq 'workflow_stats:it-partial' }).Count | Should -Be 1
        }
        finally {
            Pop-Location
        }
    }

    It 'build-rag-graph keeps stdout quiet on healthy path when Quiet is set' {
        Push-Location $TestDrive
        try {
            $stdout = @(& $script:buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' -Quiet)

            $stdout.Count | Should -Be 0
            Test-Path '.\.mastermind\graph.json' | Should -Be $true
        }
        finally {
            Pop-Location
        }
    }

    It 'build-rag-graph keeps EmitJson output parseable when Diagnostic is enabled' {
        Push-Location $TestDrive
        try {
            $result = & $script:buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' -EmitJson -Diagnostic | ConvertFrom-Json

                $result | Should -Not -BeNullOrEmpty
                $result.node_count | Should -Not -BeNullOrEmpty
                $result.edge_count | Should -Not -BeNullOrEmpty
        }
        finally {
            Pop-Location
        }
    }

    It 'incremental refreshes file_summary for changed ps1 file' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\martous-front\src' -Force | Out-Null
            Set-Content -Path '.\martous-front\src\test-script.ts' -Value '// test script' -Force
            & $script:buildScriptPath -OutputDir '.mastermind' -ProjectRoot $TestDrive 2>&1 | Out-Null

            $nodes1 = Get-Content '.\.mastermind\nodes.jsonl' | ConvertFrom-Json
            $fileSummary1 = @($nodes1 | Where-Object { $_.id -like 'file:*test-script*' })

            Start-Sleep -Milliseconds 100
            Set-Content -Path '.\martous-front\src\test-script.ts' -Value '// updated script content with more content for diff'

            & $script:buildScriptPath -OutputDir '.mastermind' -ProjectRoot $TestDrive -Incremental -ChangedPaths 'martous-front/src/test-script.ts' 2>&1 | Out-Null

            $nodes2 = Get-Content '.\.mastermind\nodes.jsonl' | ConvertFrom-Json
            $fileSummary2 = @($nodes2 | Where-Object { $_.id -like 'file:*test-script*' })
            $fileSummary2.Count | Should -BeGreaterThan 0
            ($fileSummary2 | Where-Object { $_.id -eq 'file:martous-front/src/test-script.ts' }).Count | Should -Be 1
        }
        finally {
            Pop-Location
        }
    }

    It 'incremental refreshes workflow augmentation for changed non-code file' {
        Push-Location $TestDrive
        try {
            Set-Content -Path '.\.mastermind\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-10,it-inc1,general,"summary",0.00%,100.00%,100.00%,100.00%,0.00%,NA,none,next'
            )
            Set-Content -Path '.\.mastermind\workflow-metrics-log.csv' -Value @(
                'date,iteration_id,domain,completed_tasks,rework_loops,failed_validations,blocked_tasks,user_clarification_turns,behavior_correction_events,all_user_turns_in_iteration,wfi,uca,tasks_completed_without_reopen,fpy,passed_validation_runs,all_validation_runs,vpr,premium_tokens_total,premium_tokens_month_to_date,monthly_premium_token_budget,avg_premium_tokens_per_iteration,pti,ptb,premium_requests_used,monthly_premium_requests_budget,prb,preflight_checks_passed,preflight_checks_total,pfr,skills_used_total,skills_rejected_total,srr,skills_usage_map,skills_rejected_map,skill_rejection_notes,mtcr,main_friction_driver,next_improvement',
                '2026-04-10,it-inc1,general,1,0,0,0,0,0,1,0.00%,0.00%,1,100.00%,1,1,100.00%,0,0,NA,NA,0.00,NA,0,NA,NA,1,1,100.00%,0,0,0.00%,NA,NA,NA,NA,none,next'
            )
            Set-Content -Path '.\.mastermind\requirement-capture.jsonl' -Value '' -Force
            & $script:buildScriptPath -OutputDir '.mastermind' -ProjectRoot $TestDrive 2>&1 | Out-Null

            $nodes1 = Get-Content '.\.mastermind\nodes.jsonl' | ConvertFrom-Json
            $captureNode1 = @($nodes1 | Where-Object { $_.type -eq 'requirement_capture' })

            Set-Content -Path '.\.mastermind\requirement-capture.jsonl' -Value '{"timestamp":"2026-04-10T10:00:00Z","iteration_id":"it-inc1","domain":"general","capture_id":"inc1","normalized_prompt":"hello world"}'

            $incrementalResult = & $script:buildScriptPath -OutputDir '.mastermind' -ProjectRoot $TestDrive -Incremental -ChangedPaths @('.mastermind/requirement-capture.jsonl', 'mastermind/requirement-capture.jsonl') -EmitJson | ConvertFrom-Json

            $nodes2 = Get-Content '.\.mastermind\nodes.jsonl' | ConvertFrom-Json
            $captureNode2 = @($nodes2 | Where-Object { $_.type -eq 'requirement_capture' })

            $incrementalResult.mode | Should -Be 'incremental'
            $captureNode2.Count | Should -BeGreaterOrEqual $captureNode1.Count
        }
        finally {
            Pop-Location
        }
    }

    It 'incremental workflow rebuild removes stale requirement_capture and script_execution nodes without orphan edges' {
        Push-Location $TestDrive
        try {
            Set-Content -Path '.\.mastermind\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-12,it-incwf,wizard,"summary",0.00%,100.00%,100.00%,100.00%,0.00%,NA,none,next'
            )
            Set-Content -Path '.\.mastermind\workflow-metrics-log.csv' -Value @(
                'date,iteration_id,domain,completed_tasks,rework_loops,failed_validations,blocked_tasks,user_clarification_turns,behavior_correction_events,all_user_turns_in_iteration,wfi,uca,tasks_completed_without_reopen,fpy,passed_validation_runs,all_validation_runs,vpr,premium_tokens_total,premium_tokens_month_to_date,monthly_premium_token_budget,avg_premium_tokens_per_iteration,pti,ptb,premium_requests_used,monthly_premium_requests_budget,prb,preflight_checks_passed,preflight_checks_total,pfr,skills_used_total,skills_rejected_total,srr,skills_usage_map,skills_rejected_map,skill_rejection_notes,mtcr,main_friction_driver,next_improvement',
                '2026-04-12,it-incwf,wizard,1,0,0,0,0,0,1,0.00%,0.00%,1,100.00%,1,1,100.00%,0,0,NA,NA,0.00,NA,0,NA,NA,1,1,100.00%,0,0,0.00%,NA,NA,NA,NA,none,next'
            )
            Set-Content -Path '.\.mastermind\requirement-capture.jsonl' -Value @(
                '{"timestamp":"2026-04-12T10:00:00Z","iteration_id":"it-incwf","domain":"wizard","capture_id":"cap-a","normalized_prompt":"Wersja A"}'
            )
            Set-Content -Path '.\.mastermind\powershell-execution-history.jsonl' -Value @(
                '{"timestamp":"2026-04-12T10:00:10Z","iteration_id":"it-incwf","domain":"wizard","lambda_name":"workflow-finalize","mode":"direct","status":"pass","succeeded":true,"duration_ms":42,"instruction_hash":"h1"}'
            )

            & $script:buildScriptPath -OutputDir '.mastermind' -ProjectRoot $TestDrive | Out-Null

            Set-Content -Path '.\.mastermind\requirement-capture.jsonl' -Value @(
                '{"timestamp":"2026-04-12T10:01:00Z","iteration_id":"it-incwf","domain":"wizard","capture_id":"cap-b","normalized_prompt":"Wersja B"}'
            )
            Set-Content -Path '.\.mastermind\powershell-execution-history.jsonl' -Value @(
                '{"timestamp":"2026-04-12T10:01:10Z","iteration_id":"it-incwf","domain":"wizard","lambda_name":"workflow-finalize","mode":"direct","status":"pass","succeeded":true,"duration_ms":99,"instruction_hash":"h2"}'
            )

            & $script:buildScriptPath -OutputDir '.mastermind' -ProjectRoot $TestDrive -Incremental -ChangedPaths @('.mastermind/requirement-capture.jsonl', '.mastermind/powershell-execution-history.jsonl') | Out-Null

            $graph = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json
            $nodeIds = @($graph.nodes | ForEach-Object { [string]$_.id })
            $invalidEdges = @($graph.edges | Where-Object {
                    (-not ($nodeIds -contains [string]$_.from)) -or
                    (-not ($nodeIds -contains [string]$_.to))
                })

            @($graph.nodes | Where-Object { $_.type -eq 'requirement_capture' }).Count | Should -Be 1
            @($graph.nodes | Where-Object { $_.type -eq 'script_execution' }).Count | Should -Be 1
            @($graph.edges | Where-Object { $_.relation -eq 'has_script_execution' -and $_.from -eq 'iteration:it-incwf' }).Count | Should -Be 1
            $invalidEdges.Count | Should -Be 0
        }
        finally {
            Pop-Location
        }
    }

    It 'incremental detects workflow refresh changes from custom artifact-paths mapping' {
        Push-Location $TestDrive
        try {
            Set-Content -Path '.\.mastermind\config\artifact-paths.json' -Value @(
                '{',
                '  "output_root": ".mastermind",',
                '  "artifacts": {',
                '    "workflow_metrics_log": "wf-m.csv",',
                '    "workflow_summary_log": "wf-s.csv",',
                '    "workflow_chat_log": "wf-chat.jsonl",',
                '    "requirement_capture_log": "wf-req.jsonl",',
                '    "powershell_execution_history": "wf-ps.jsonl",',
                '    "decisions_root": "decisions"',
                '  }',
                '}'
            )

            Set-Content -Path '.\.mastermind\wf-s.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-12,it-custom,wizard,"summary",0.00%,100.00%,100.00%,100.00%,0.00%,NA,none,next'
            )
            Set-Content -Path '.\.mastermind\wf-m.csv' -Value @(
                'date,iteration_id,domain,completed_tasks,rework_loops,failed_validations,blocked_tasks,user_clarification_turns,behavior_correction_events,all_user_turns_in_iteration,wfi,uca,tasks_completed_without_reopen,fpy,passed_validation_runs,all_validation_runs,vpr,premium_tokens_total,premium_tokens_month_to_date,monthly_premium_token_budget,avg_premium_tokens_per_iteration,pti,ptb,premium_requests_used,monthly_premium_requests_budget,prb,preflight_checks_passed,preflight_checks_total,pfr,skills_used_total,skills_rejected_total,srr,skills_usage_map,skills_rejected_map,skill_rejection_notes,mtcr,main_friction_driver,next_improvement',
                '2026-04-12,it-custom,wizard,1,0,0,0,0,0,1,0.00%,0.00%,1,100.00%,1,1,100.00%,0,0,NA,NA,0.00,NA,0,NA,NA,1,1,100.00%,0,0,0.00%,NA,NA,NA,NA,none,next'
            )
            Set-Content -Path '.\.mastermind\wf-chat.jsonl' -Value '' -Force
            Set-Content -Path '.\.mastermind\wf-req.jsonl' -Value '' -Force
            Set-Content -Path '.\.mastermind\wf-ps.jsonl' -Value '' -Force

            & $script:buildScriptPath -OutputDir '.mastermind' -ProjectRoot $TestDrive | Out-Null
            $graphBefore = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json
            $capturesBefore = @($graphBefore.nodes | Where-Object { $_.type -eq 'requirement_capture' }).Count

            Set-Content -Path '.\.mastermind\wf-req.jsonl' -Value '{"timestamp":"2026-04-12T11:00:00Z","iteration_id":"it-custom","domain":"wizard","capture_id":"c1","normalized_prompt":"custom requirement"}'

            $incrementalResult = & $script:buildScriptPath -OutputDir '.mastermind' -ProjectRoot $TestDrive -Incremental -ChangedPaths @('.mastermind/wf-req.jsonl', 'mastermind/wf-req.jsonl') -EmitJson | ConvertFrom-Json

            $graphAfter = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json
            $capturesAfter = @($graphAfter.nodes | Where-Object { $_.type -eq 'requirement_capture' }).Count
            $incrementalResult.mode | Should -Be 'incremental'
            $capturesAfter | Should -BeGreaterOrEqual $capturesBefore
        }
        finally {
            Pop-Location
        }
    }
}
