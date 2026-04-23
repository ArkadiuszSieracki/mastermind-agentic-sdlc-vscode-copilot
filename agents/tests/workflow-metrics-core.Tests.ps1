Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

BeforeAll {
    . (Join-Path $PSScriptRoot '..\workflow-metrics-core.ps1')
}

Describe 'workflow-metrics-core knowledge coverage' {
    It 'detects code, decision, chat and stats categories from changed paths' {
        $coverage = Get-RagKnowledgeCoverage -ChangedPaths @(
            'Martous/ModelManagement/Services/ModelEvaluationService.cs',
            '.mastermind/decisions/split-model-eval.json',
            '.mastermind/workflow-chat-log.jsonl',
            '.mastermind/workflow-metrics-log.csv'
        )

        $coverage.has_code | Should -Be $true
        $coverage.has_decision | Should -Be $true
        $coverage.has_chat | Should -Be $true
        $coverage.has_stats | Should -Be $true
        $coverage.matched_categories | Should -Be 4
    }

    It 'returns zero matched categories for unrelated files' {
        $coverage = Get-RagKnowledgeCoverage -ChangedPaths @(
            '.github/agents/README.md',
            'docker-compose.yml'
        )

        $coverage.has_code | Should -Be $false
        $coverage.has_decision | Should -Be $false
        $coverage.has_chat | Should -Be $false
        $coverage.has_stats | Should -Be $false
        $coverage.matched_categories | Should -Be 0
    }

    It 'returns missing workflow phases when telemetry lacks required phases' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents' -Force | Out-Null
            Set-Content -Path '.\.github\agents\query-telemetry.csv' -Value @(
                'date,query_hash,answer_mode,workflow_phase,query_type,cache_hit,result_count,actionable_hit,freshness_hit_rate,decision_grounding_rate,context_chars,context_lines,output_chars_generated,output_lines_generated,context_waste_ratio,input_tokens_est,output_tokens_est,latency_ms,usefulness_score,top_node_ids',
                '2026-04-10T09:00:00,q1,retrieval,analysis,general,0,1,1,0,0,120,1,40,1,66,30,10,50,70,"a"'
            )

            $phaseCoverage = Get-RagWorkflowPhaseCoverage -QueryTelemetryPath '.\.github\agents\query-telemetry.csv' -Date '2026-04-10' -RequiredPhases @('analysis', 'implementation', 'review')
            @($phaseCoverage.missing_phases).Count | Should -Be 2
            @($phaseCoverage.missing_phases) -contains 'implementation' | Should -Be $true
            @($phaseCoverage.missing_phases) -contains 'review' | Should -Be $true
        }
        finally {
            Pop-Location
        }
    }
}

Describe 'Append-CsvRecord' {
    BeforeEach {
        $script:testCsv = Join-Path $TestDrive 'test-log.csv'
        Remove-Item -Path $script:testCsv -ErrorAction SilentlyContinue
    }

    It 'tworzy plik z headerem i data line gdy plik nie istnieje' {
        $lines = @('"date","iteration_id","domain"', '"2026-04-16","iter-1","rag"')
        Append-CsvRecord -Path $script:testCsv -CsvLines $lines
        $content = Get-Content $script:testCsv
        $content.Count | Should -Be 2
        $content[0] | Should -Be '"date","iteration_id","domain"'
        $content[1] | Should -Be '"2026-04-16","iter-1","rag"'
    }

    It 'appenduje nowy wpis gdy iteration_id jest inny' {
        $lines1 = @('"date","iteration_id","domain"', '"2026-04-16","iter-1","rag"')
        $lines2 = @('"date","iteration_id","domain"', '"2026-04-16","iter-2","rag"')
        Append-CsvRecord -Path $script:testCsv -CsvLines $lines1
        Append-CsvRecord -Path $script:testCsv -CsvLines $lines2
        $content = Get-Content $script:testCsv
        $content.Count | Should -Be 3
    }

    It 'pomija duplikat gdy ten sam iteration_id juz istnieje' {
        $lines = @('"date","iteration_id","domain"', '"2026-04-16","iter-1","rag"')
        Append-CsvRecord -Path $script:testCsv -CsvLines $lines
        Append-CsvRecord -Path $script:testCsv -CsvLines $lines
        Append-CsvRecord -Path $script:testCsv -CsvLines $lines
        $content = Get-Content $script:testCsv
        $content.Count | Should -Be 2
    }

    It 'pomija duplikat nawet gdy dane w linii sa rozne ale iteration_id ten sam' {
        $lines1 = @('"date","iteration_id","domain"', '"2026-04-16","iter-1","rag"')
        $lines2 = @('"date","iteration_id","domain"', '"2026-04-17","iter-1","other"')
        Append-CsvRecord -Path $script:testCsv -CsvLines $lines1
        Append-CsvRecord -Path $script:testCsv -CsvLines $lines2
        $content = Get-Content $script:testCsv
        $content.Count | Should -Be 2
    }
}
