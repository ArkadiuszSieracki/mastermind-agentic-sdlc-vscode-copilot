Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'RAG query optimizer' {
    BeforeAll {
        . 'c:\Repos\MartousHome\.github\agents\rag\rag-common.ps1'
        $queryScriptPath = 'c:\Repos\MartousHome\.github\agents\query-rag-graph.ps1'
        $artifactPathsSource = 'c:\Repos\MartousHome\.mastermind\config\artifact-paths.json'
    }

    BeforeEach {
        $configDir = Join-Path $TestDrive '.mastermind\config'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        Copy-Item -Path $artifactPathsSource -Destination (Join-Path $configDir 'artifact-paths.json') -Force
    }

    It 'uses deterministic gate and context budget for workflow status query' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"trend:domain:wizard","type":"trend_snapshot","title":"Trend wizard","text":"window=3 | avg_wfi=80.00% | avg_vpr=70.00%","domain":"wizard","path":"","tags":["workflow"],"metadata":{}}',
                '{"id":"incident:it-1","type":"incident","title":"Incident it-1","text":"failed_validations=1","domain":"wizard","path":"","tags":["workflow"],"metadata":{}}',
                '{"id":"test_signal:it-1","type":"test_signal","title":"Test signal it-1","text":"status=warn","domain":"wizard","path":"","tags":["workflow"],"metadata":{}}',
                '{"id":"change_set:it-1","type":"change_set","title":"Change set it-1","text":"files=2","domain":"wizard","path":"","tags":["workflow"],"metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value @()
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value '{"workflow":["trend:domain:wizard"]}'

            $result = & $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -Query 'status workflow wizard' -Domain 'wizard' -Limit 10 -MaxContextNodes 2 -ContextCharBudget 120 -EmitJson | ConvertFrom-Json

            $result.answer_mode | Should -Be 'deterministic'
            $result.deterministic_answer | Should -Match 'status\[wizard\]'
            $result.context_window.node_count | Should -BeLessThan 3
            $result.context_window.total_chars | Should -BeLessThan 121
            $result.utility.usefulness_score | Should -BeGreaterThan 0
            $result.quality.query_type | Should -Be 'status'
            $result.quality.actionable_hit | Should -Be 1
            $result.quality.context_waste_ratio | Should -BeGreaterThan -1
        }
        finally {
            Pop-Location
        }
    }

    It 'writes query cache file for repeated answers' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"feature:a.feature","type":"feature","title":"A feature","text":"Feature content","domain":"wizard","path":"","tags":["feature"],"metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value @()
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value '{"feature":["feature:a.feature"]}'

            & $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -Query 'feature' -DisableDeterministicGate -EmitJson | Out-Null

            Test-Path '.\.github\agents\rag\query-cache.json' | Should -Be $true
            $cacheRaw = Get-Content '.\.github\agents\rag\query-cache.json' -Raw
            $cacheRaw.Length | Should -BeGreaterThan 10
        }
        finally {
            Pop-Location
        }
    }

    It 'routes architecture query to retrieval and emits answer contract' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"decision:split-model","type":"decision","title":"Split model","text":"domain split for wizard","domain":"wizard","path":"","tags":["decision"],"metadata":{}}',
                '{"id":"summary:file:martous-front/src/wizard/model/wizard.ts","type":"file_summary","title":"wizard model","text":"symbols=state; capabilities=wizard-orchestration","domain":"wizard","path":"","tags":["summary"],"metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value @()
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value '{"architecture":["decision:split-model"],"wizard":["decision:split-model","summary:file:martous-front/src/wizard/model/wizard.ts"],"decision":["decision:split-model"]}'

            $result = & $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -Query 'architecture decision wizard' -WorkflowPhase review -Limit 5 -EmitJson | ConvertFrom-Json

            $result.answer_mode | Should -Be 'retrieval'
            $result.answer_contract | Should -Not -BeNullOrEmpty
            $result.answer_contract.intents[0] | Should -Be 'architecture'
            @($result.answer_contract.referenced_node_ids).Count | Should -BeGreaterThan 0
            $result.contract_transparency_v1 | Should -Not -BeNullOrEmpty
            $result.contract_transparency_v1.fit_assessment.verdict | Should -Not -BeNullOrEmpty
            $result.contract_transparency_v1.final_decision.rejected | Should -BeOfType 'bool'
        }
        finally {
            Pop-Location
        }
    }

    It 'rejects architecture query when decision grounding is missing' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"summary:file:martous-front/src/wizard/model/wizard.ts","type":"file_summary","title":"wizard model","text":"symbols=state; capabilities=wizard-orchestration","domain":"wizard","path":"","tags":["summary"],"metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value @()
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value '{"architecture":["summary:file:martous-front/src/wizard/model/wizard.ts"],"wizard":["summary:file:martous-front/src/wizard/model/wizard.ts"]}'

            $result = & $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -Query 'architecture wizard' -WorkflowPhase review -Limit 5 -DisableDeterministicGate -EmitJson | ConvertFrom-Json

            $result.contract_transparency_v1.final_decision.rejected | Should -Be $true
            $result.contract_transparency_v1.fit_assessment.verdict | Should -Be 'block'
            @($result.contract_transparency_v1.rejected_results).Count | Should -BeGreaterThan 0
        }
        finally {
            Pop-Location
        }
    }

    It 'writes telemetry with transparency reject verdict for reject path' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"summary:file:martous-front/src/wizard/model/wizard.ts","type":"file_summary","title":"wizard model","text":"symbols=state; capabilities=wizard-orchestration","domain":"wizard","path":"","tags":["summary"],"metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value @()
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value '{"architecture":["summary:file:martous-front/src/wizard/model/wizard.ts"],"wizard":["summary:file:martous-front/src/wizard/model/wizard.ts"]}'

            & $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -Query 'architecture wizard' -WorkflowPhase review -Limit 5 -DisableDeterministicGate -EmitJson | Out-Null

            $telemetryPath = '.\.mastermind\query-telemetry.csv'
            Test-Path $telemetryPath | Should -Be $true
            $rows = @(Import-Csv -Path $telemetryPath)
            $rows.Count | Should -BeGreaterThan 0
            $last = $rows[$rows.Count - 1]
            $last.transparency_verdict | Should -Be 'block'
            $last.transparency_rejected | Should -Be '1'
        }
        finally {
            Pop-Location
        }
    }

    It 'filters generated artifacts in code-first mode and keeps code-first results' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"code:wizard-hook","type":"code_file","title":"Wizard Hook","text":"wizard orchestration hook","domain":"wizard","path":"martous-front/src/wizard/hooks/use-wizard.ts","tags":["code"],"metadata":{}}',
                '{"id":"summary:file:docs/wiki-pack/wizard.md","type":"file_summary","title":"Generated wiki pack","text":"generated artifact for wizard","domain":"wizard","path":"docs/wiki-pack/wizard.md","tags":["summary"],"metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value @()
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value '{"wizard":["code:wizard-hook","summary:file:docs/wiki-pack/wizard.md"],"hook":["code:wizard-hook"]}'

            $result = & $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -Query 'wizard hook' -DisableDeterministicGate -Limit 5 -EmitJson | ConvertFrom-Json

            @($result.results | Where-Object { $_.node.path -like 'docs/wiki-pack/*' }).Count | Should -Be 0
            @($result.results | Where-Object { $_.node.type -eq 'code_file' }).Count | Should -BeGreaterThan 0
        }
        finally {
            Pop-Location
        }
    }

    It 'enforces code-first hard cap of 80 percent for limit 5 when candidates are available' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"code:1","type":"code_file","title":"Code 1","text":"wizard impl","domain":"wizard","path":"martous-front/src/wizard/components/a.tsx","tags":["code"],"metadata":{}}',
                '{"id":"summary:file:martous-front/src/wizard/hooks/use-a.ts","type":"file_summary","title":"Summary A","text":"wizard hook summary","domain":"wizard","path":"martous-front/src/wizard/hooks/use-a.ts","tags":["summary"],"metadata":{}}',
                '{"id":"feature:one","type":"feature","title":"Feature One","text":"wizard flow feature","domain":"wizard","path":"martous-front/src/wizard/model/feature-one.ts","tags":["feature"],"metadata":{}}',
                '{"id":"feature-summary:one","type":"feature_summary","title":"Feature Summary One","text":"wizard feature summary","domain":"wizard","path":"martous-front/src/wizard/model/feature-summary-one.ts","tags":["summary"],"metadata":{}}',
                '{"id":"decision:one","type":"decision","title":"Decision One","text":"wizard decision record","domain":"wizard","path":"docs/architecture/adr-one.md","tags":["decision"],"metadata":{}}',
                '{"id":"incident:one","type":"incident","title":"Incident One","text":"wizard failure incident","domain":"wizard","path":"Martous/domains/wizard/logs/incident-one.log","tags":["incident"],"metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value @()
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value '{"wizard":["code:1","summary:file:martous-front/src/wizard/hooks/use-a.ts","feature:one","feature-summary:one","decision:one","incident:one"],"feature":["feature:one","feature-summary:one"],"decision":["decision:one"]}'

            $result = & $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -Query 'wizard feature implementation' -DisableDeterministicGate -Limit 5 -EmitJson | ConvertFrom-Json

            $codeFirstCount = @($result.results | Where-Object { @('code_file', 'file_summary', 'feature', 'feature_summary') -contains [string]$_.node.type }).Count
            $codeFirstCount | Should -BeGreaterThan 3
        }
        finally {
            Pop-Location
        }
    }

    It 'applies intent-aware reranking for architecture query' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"decision:architecture:split","type":"decision","title":"Architecture split decision","text":"domain architecture decision adr","domain":"wizard","path":"docs/architecture/adr-001-split.md","tags":["decision"],"metadata":{}}',
                '{"id":"noise:neutral","type":"file_summary","title":"Neutral summary","text":"architecture notes wizard","domain":"wizard","path":"martous-front/src/wizard/readme.md","tags":["summary"],"metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value @()
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value '{"architecture":["decision:architecture:split","noise:neutral"],"wizard":["decision:architecture:split","noise:neutral"],"decision":["decision:architecture:split"]}'

            $result = & $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -Query 'architecture wizard decision' -DisableDeterministicGate -Limit 5 -EmitJson | ConvertFrom-Json

            $result.results[0].node.id | Should -Be 'decision:architecture:split'
        }
        finally {
            Pop-Location
        }
    }

    It 'emits context_brief_v1 with top files risks and recommended tests when data exists' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"code:ctx","type":"code_file","title":"Context code","text":"wizard implementation","domain":"wizard","path":"martous-front/src/wizard/hooks/use-context.ts","tags":["code"],"metadata":{}}',
                '{"id":"incident:ctx","type":"incident","title":"Risk incident","text":"runtime failure","domain":"wizard","path":"Martous/domains/wizard/handlers/context.cs","tags":["incident"],"metadata":{}}',
                '{"id":"test:signal:ctx","type":"test_signal","title":"BDD regression risk","text":"cucumber regression","domain":"wizard","path":"martous-front/src/wizard/tests/context.feature","tags":["test"],"metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value @()
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value '{"wizard":["code:ctx","incident:ctx","test:signal:ctx"],"context":["code:ctx","incident:ctx","test:signal:ctx"],"risk":["incident:ctx"]}'

            $result = & $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -Query 'wizard context risk' -DisableDeterministicGate -Limit 5 -EmitJson | ConvertFrom-Json

            $result.context_brief_v1 | Should -Not -BeNullOrEmpty
            @($result.context_brief_v1.top_files).Count | Should -BeGreaterThan 0
            @($result.context_brief_v1.risks).Count | Should -BeGreaterThan 0
            @($result.context_brief_v1.recommended_tests).Count | Should -BeGreaterThan 0
        }
        finally {
            Pop-Location
        }
    }

    It 'keeps stdout quiet for non-json query output when Quiet is set' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"feature:a.feature","type":"feature","title":"A feature","text":"Feature content","domain":"wizard","path":"","tags":["feature"],"metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value @()
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value '{"feature":["feature:a.feature"]}'

            $stdout = @(& $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -Query 'feature' -DisableDeterministicGate -Quiet)

            $stdout.Count | Should -Be 0
        }
        finally {
            Pop-Location
        }
    }

    It 'keeps stdout quiet by default for non-json query output' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"feature:a.feature","type":"feature","title":"A feature","text":"Feature content","domain":"wizard","path":"","tags":["feature"],"metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value @()
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value '{"feature":["feature:a.feature"]}'

            $stdout = @(& $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -Query 'feature' -DisableDeterministicGate)

            $stdout.Count | Should -Be 0
        }
        finally {
            Pop-Location
        }
    }

    It 'OutputMode quiet keeps stdout empty for non-json query output' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"feature:a.feature","type":"feature","title":"A feature","text":"Feature content","domain":"wizard","path":"","tags":["feature"],"metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value @()
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value '{"feature":["feature:a.feature"]}'

            $stdout = @(& $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -Query 'feature' -DisableDeterministicGate -OutputMode quiet)

            $stdout.Count | Should -Be 0
        }
        finally {
            Pop-Location
        }
    }

    It 'OutputMode normal emits human-readable query output' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"feature:a.feature","type":"feature","title":"A feature","text":"Feature content","domain":"wizard","path":"","tags":["feature"],"metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value @()
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value '{"feature":["feature:a.feature"]}'

            $stdout = @(& $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -Query 'feature' -DisableDeterministicGate -OutputMode normal)

            $stdout.Count | Should -BeGreaterThan 0
            $stdout[0] | Should -Match '^RAG query results:'
        }
        finally {
            Pop-Location
        }
    }

    It 'keeps EmitJson output parseable when Diagnostic is enabled for query' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"feature:a.feature","type":"feature","title":"A feature","text":"Feature content","domain":"wizard","path":"","tags":["feature"],"metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value @()
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value '{"feature":["feature:a.feature"]}'

            $result = & $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -Query 'feature' -DisableDeterministicGate -EmitJson -Diagnostic | ConvertFrom-Json

            $result | Should -Not -BeNullOrEmpty
            $result.result_count | Should -Be 1
        }
        finally {
            Pop-Location
        }
    }

    It 'EmitJson stays parseable when OutputMode diagnostic is used' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"feature:a.feature","type":"feature","title":"A feature","text":"Feature content","domain":"wizard","path":"","tags":["feature"],"metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value @()
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value '{"feature":["feature:a.feature"]}'

            $result = & $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -Query 'feature' -DisableDeterministicGate -EmitJson -OutputMode diagnostic | ConvertFrom-Json

            $result | Should -Not -BeNullOrEmpty
            $result.result_count | Should -Be 1
        }
        finally {
            Pop-Location
        }
    }
}
