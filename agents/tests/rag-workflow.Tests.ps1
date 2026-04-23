Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'RAG workflow scripts' {
    BeforeAll {
        $buildScriptPath = 'c:\Repos\MartousHome\.github\agents\build-rag-graph.ps1'
        $queryScriptPath = 'c:\Repos\MartousHome\.github\agents\query-rag-graph.ps1'
        $validateRagScriptPath = 'c:\Repos\MartousHome\.github\agents\validate-rag-graph.ps1'
        $ingestDecisionScriptPath = 'c:\Repos\MartousHome\.github\agents\rag\rag-ingest-decision.ps1'
        $logMetricsScriptPath = 'c:\Repos\MartousHome\.github\agents\log-workflow-metrics.ps1'
        $artifactPathsSource = 'c:\Repos\MartousHome\.mastermind\config\artifact-paths.json'
    }

    BeforeEach {
        $configDir = Join-Path $TestDrive '.mastermind\config'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        Copy-Item -Path $artifactPathsSource -Destination (Join-Path $configDir 'artifact-paths.json') -Force

        $ragDir = Join-Path $TestDrive '.github\agents\rag'
        New-Item -ItemType Directory -Path $ragDir -Force | Out-Null
        Set-Content -Path (Join-Path $ragDir 'full-build.marker') -Value 'test-marker'
    }

    It 'build-rag-graph includes semantic summaries capabilities and dependencies' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\skills\workflow-optimizer' -Force | Out-Null
            Set-Content -Path '.\.github\skills\workflow-optimizer\SKILL.md' -Value @(
                '---'
                'name: workflow-optimizer'
                'description: test skill'
                '---'
                'content'
            )

            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\tests' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\tests\steps' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\components' -Force | Out-Null
            Set-Content -Path '.\martous-front\src\wizard\tests\wizard.feature' -Value @(
                'Feature: Wizard'
            )
            Set-Content -Path '.\martous-front\src\wizard\tests\steps\wizard.steps.ts' -Value @(
                "Then('wizard should work', function () {})"
            )
            Set-Content -Path '.\martous-front\src\wizard\components\DependencyB.ts' -Value @(
                'export const dependencyB = 1;'
            )
            Set-Content -Path '.\martous-front\src\wizard\components\DependencyA.ts' -Value @(
                "import { dependencyB } from './DependencyB';"
                'export const dependencyA = dependencyB;'
            )
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\model' -Force | Out-Null
            Set-Content -Path '.\martous-front\src\wizard\model\wizard.ts' -Value 'import { wizardStore } from "../store/wizard-store"; export const wizard = wizardStore;'
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\store' -Force | Out-Null
            Set-Content -Path '.\martous-front\src\wizard\store\wizard-store.ts' -Value 'export const wizardStore = { ready: true };'

            New-Item -ItemType Directory -Path '.\.mastermind\decisions' -Force | Out-Null
            Set-Content -Path '.\.mastermind\decisions\split-panel.json' -Value @(
                '{'
                '  "id": "split-panel",'
                '  "title": "Split panel",'
                '  "summary": "Decision test",'
                '  "domain": "wizard",'
                '  "status": "accepted",'
                '  "date": "2026-01-01",'
                '  "tags": ["split"],'
                '  "files": ["martous-front/src/wizard/components/Panel.tsx"],'
                '  "features": ["martous-front/src/wizard/tests/wizard.feature"]'
                '}'
            )

            & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' | Out-Null
                $graph = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json
            $decisionNode = $graph.nodes | Where-Object { $_.id -eq 'decision:split-panel' } | Select-Object -First 1
            $decisionFeatureEdge = $graph.edges | Where-Object { $_.from -eq 'decision:split-panel' -and $_.relation -eq 'relates_to_feature' -and $_.to -eq 'feature:martous-front/src/wizard/tests/wizard.feature' } | Select-Object -First 1
            $featureNode = $graph.nodes | Where-Object { $_.id -eq 'feature:martous-front/src/wizard/tests/wizard.feature' } | Select-Object -First 1
            $codeFileNode = $graph.nodes | Where-Object { $_.type -eq 'code_file' } | Select-Object -First 1
            $featureSummaryNode = $graph.nodes | Where-Object { $_.type -eq 'feature_summary' -and $_.path -eq 'martous-front/src/wizard/tests/wizard.feature' } | Select-Object -First 1
            $fileSummaryEdge = if ($null -ne $featureNode -and $null -ne $featureSummaryNode) {
                $graph.edges | Where-Object { $_.from -eq $featureNode.id -and $_.relation -eq 'has_summary' -and $_.to -eq $featureSummaryNode.id } | Select-Object -First 1
            }
            else {
                $null
            }
            $capabilityEdge = $graph.edges | Where-Object { $_.from -eq 'decision:split-panel' -and $_.relation -eq 'supports_tech_feature' } | Select-Object -First 1

            $decisionNode.id | Should -Be 'decision:split-panel'
            ($null -ne $decisionFeatureEdge) | Should -Be $true
            ($null -ne $featureNode) | Should -Be $true
            ($null -ne $codeFileNode) | Should -Be $true
            ($null -ne $featureSummaryNode) | Should -Be $true
            ($null -ne $fileSummaryEdge) | Should -Be $true
            ($null -ne $capabilityEdge) | Should -Be $true
        }
        finally {
            Pop-Location
        }
    }

    It 'build-rag-graph includes feature conversation and workflow stats nodes from logs' {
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
                '2026-04-09,it-xyz,wizard,1,0,0,0,0,0,1,0.00%,0.00%,1,100.00%,1,1,100.00%,0,0,NA,NA,0.00,NA,0,NA,NA,1,1,100.00%,0,0,0.00%,NA,NA,NA,NA,none,keep incremental'
            )

            Set-Content -Path '.\.mastermind\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-09,it-xyz,wizard,"WFI 0.00% | VPR 100.00%",0.00%,100.00%,100.00%,100.00%,0.00%,NA,none,keep incremental'
            )

            & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' | Out-Null
                $graph = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json

            @($graph.nodes | Where-Object { $_.type -eq 'feature' }).Count | Should -BeGreaterThan 0
            @($graph.nodes | Where-Object { $_.type -eq 'conversation' }).Count | Should -BeGreaterThan 0
            @($graph.nodes | Where-Object { $_.type -eq 'workflow_update' }).Count | Should -BeGreaterThan 0
            @($graph.nodes | Where-Object { $_.type -eq 'workflow_stats' }).Count | Should -BeGreaterThan 0
        }
        finally {
            Pop-Location
        }
    }

    It 'query-rag-graph excludes stale entries and keeps fresh scored results' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\components' -Force | Out-Null
            Set-Content -Path '.\martous-front\src\wizard\components\Fresh.ts' -Value 'export const fresh = true;'
            Set-Content -Path '.\martous-front\src\wizard\components\Stale.ts' -Value 'export const stale = true;'
            $freshHash = (Get-FileHash -Path '.\martous-front\src\wizard\components\Fresh.ts' -Algorithm SHA256).Hash.ToLowerInvariant()
            $freshNode = ('{{"id":"file:martous-front/src/wizard/components/Fresh.ts","type":"code_file","title":"Fresh","text":"wizard component","domain":"wizard","path":"martous-front/src/wizard/components/Fresh.ts","tags":["code"],"metadata":{{"hash":"{0}"}}}}' -f $freshHash)
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                $freshNode,
                '{"id":"file:martous-front/src/wizard/components/Stale.ts","type":"code_file","title":"Stale","text":"wizard component","domain":"wizard","path":"martous-front/src/wizard/components/Stale.ts","tags":["code"],"metadata":{"hash":"deadbeef"}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value @(
                '{"from":"file:martous-front/src/wizard/components/Fresh.ts","relation":"belongs_to_domain","to":"domain:wizard","metadata":{}}',
                '{"from":"file:martous-front/src/wizard/components/Stale.ts","relation":"belongs_to_domain","to":"domain:wizard","metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value @(
                '{'
                '  "wizard": ["file:martous-front/src/wizard/components/Fresh.ts", "file:martous-front/src/wizard/components/Stale.ts"]'
                '}'
            )

            $result = & $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -Query 'wizard' -EmitJson | ConvertFrom-Json

            $result.result_count | Should -Be 1
            $result.results[0].node.id | Should -Be 'file:martous-front/src/wizard/components/Fresh.ts'
            $result.results[0].freshness | Should -Be 'fresh'
        }
        finally {
            Pop-Location
        }
    }

    It 'build-rag-graph incremental requires full build marker first' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Remove-Item '.\.github\agents\rag\full-build.marker' -ErrorAction SilentlyContinue
            Remove-Item '.\.mastermind\full-build.marker' -ErrorAction SilentlyContinue

            $result = & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' -Incremental -EmitJson | ConvertFrom-Json

            $result.mode | Should -Be 'fallback-full-required'
            $result.reason | Should -Be 'first-build-requires-full'
        }
        finally {
            Pop-Location
        }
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
                '{"id":"file:Martous/Controllers/AudioController.cs","type":"code_file","title":"AudioController","text":"","domain":"martous\\controllers\\audiocontroller.cs","path":"Martous/Controllers/AudioController.cs","tags":["code"],"metadata":{"hash":"ffff"}}'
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
                '{"id":"file:Martous/Controllers/AudioController.cs","type":"code_file","title":"AudioController","text":"","domain":"martous\\controllers\\audiocontroller.cs","path":"Martous/Controllers/AudioController.cs","tags":["code"],"metadata":{"hash":"ffff"}}'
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

            & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' | Out-Null
                $before = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json
            @($before.nodes | Where-Object { $_.id -eq 'decision:split-model' }).Count | Should -Be 1
            @($before.nodes | Where-Object { $_.id -eq 'workflow_stats:it-partial' }).Count | Should -Be 1

            Set-Content -Path '.\martous-front\src\wizard\model\wizard.ts' -Value 'export const wizard = { step: 2 };'

            & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' -PartialRebuildScope 'index-and-summaries' | Out-Null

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
            $stdout = @(& $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' -Quiet)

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
            $result = & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' -EmitJson -Diagnostic | ConvertFrom-Json

                $result | Should -Not -BeNullOrEmpty
                $result.node_count | Should -Not -BeNullOrEmpty
                $result.edge_count | Should -Not -BeNullOrEmpty
        }
        finally {
            Pop-Location
        }
    }

    It 'incremental workflow refresh deterministically rebuilds decision layer and avoids stale hash mismatch' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.mastermind\decisions' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\.mastermind' -Force | Out-Null

            Set-Content -Path '.\.mastermind\workflow-metrics-log.csv' -Value @(
                'date,iteration_id,domain,completed_tasks,rework_loops,failed_validations,blocked_tasks,user_clarification_turns,behavior_correction_events,all_user_turns_in_iteration,wfi,uca,tasks_completed_without_reopen,fpy,passed_validation_runs,all_validation_runs,vpr,premium_tokens_total,premium_tokens_month_to_date,monthly_premium_token_budget,avg_premium_tokens_per_iteration,pti,ptb,premium_requests_used,monthly_premium_requests_budget,prb,preflight_checks_passed,preflight_checks_total,pfr,skills_used_total,skills_rejected_total,srr,skills_usage_map,skills_rejected_map,skill_rejection_notes,mtcr,main_friction_driver,next_improvement',
                '2026-04-10,it-inc,wizard,1,0,0,0,0,0,1,0.00%,0.00%,1,100.00%,1,1,100.00%,0,0,NA,NA,0.00,NA,0,NA,NA,1,1,100.00%,0,0,0.00%,NA,NA,NA,NA,none,keep incremental'
            )
            Set-Content -Path '.\.mastermind\workflow-summary-log.csv' -Value @(
                'date,iteration_id,domain,short_report,wfi,vpr,fpy,pfr,srr,prb,main_friction_driver,next_improvement',
                '2026-04-10,it-inc,wizard,"WFI 0.00% | VPR 100.00%",0.00%,100.00%,100.00%,100.00%,0.00%,NA,none,keep incremental'
            )

            Set-Content -Path '.\.mastermind\decisions\workflow-policy.json' -Value @(
                '{',
                '  "id": "workflow-policy",',
                '  "title": "Workflow policy",',
                '  "summary": "decision summary v1",',
                '  "domain": "wizard",',
                '  "status": "accepted",',
                '  "date": "2026-04-10"',
                '}'
            )

            & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' -AllowAutomaticFullRebuild | Out-Null

            Set-Content -Path '.\.mastermind\decisions\workflow-policy.json' -Value @(
                '{',
                '  "id": "workflow-policy",',
                '  "title": "Workflow policy",',
                '  "summary": "decision summary v2",',
                '  "domain": "wizard",',
                '  "status": "accepted",',
                '  "date": "2026-04-10"',
                '}'
            )

            & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' -Incremental -ChangedPaths '.mastermind/workflow-metrics-log.csv' | Out-Null

            $graph = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json
            $decisionNode = @($graph.nodes | Where-Object { $_.id -eq 'decision:workflow-policy' })[0]
            ($null -ne $decisionNode) | Should -Be $true
            ([string]$decisionNode.text) | Should -Be 'decision summary v2'

            { & $validateRagScriptPath -ProjectRoot $TestDrive -RagDir '.mastermind' -FailOnStale -FailOnPathLikeDomain | Out-Null } | Should -Not -Throw
        }
        finally {
            Pop-Location
        }
    }

}