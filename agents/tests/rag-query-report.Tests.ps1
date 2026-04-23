Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'RAG query telemetry report' {
    BeforeAll {
        $reportScriptPath = 'c:\Repos\MartousHome\.github\agents\report-rag-query-telemetry.ps1'
        $artifactPathsSource = 'c:\Repos\MartousHome\.mastermind\config\artifact-paths.json'
    }

    BeforeEach {
        $configDir = Join-Path $TestDrive '.mastermind\config'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        Copy-Item -Path $artifactPathsSource -Destination (Join-Path $configDir 'artifact-paths.json') -Force
    }

    It 'aggregates daily usefulness and benefit metrics' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.mastermind' -Force | Out-Null
            Set-Content -Path '.\.mastermind\query-telemetry.csv' -Value @(
                'date,query_hash,answer_mode,workflow_phase,query_type,cache_hit,result_count,actionable_hit,freshness_hit_rate,decision_grounding_rate,context_chars,context_lines,output_chars_generated,output_lines_generated,context_waste_ratio,input_tokens_est,output_tokens_est,latency_ms,usefulness_score,top_node_ids,transparency_verdict,transparency_rejected',
                '2026-04-10T10:00:00,h1,deterministic,analysis,status,1,5,1,60,40,500,8,180,1,64,120,40,100,81.25,"a|b",allow,0',
                '2026-04-10T11:00:00,h2,retrieval,implementation,debug,0,0,0,10,5,700,10,90,1,87.14,150,20,210,42.00,"c",block,1',
                '2026-04-09T11:00:00,h3,retrieval,review,test,1,3,1,70,30,600,9,140,1,76.67,130,35,160,74.00,"d",allow,0'
            )

            $report = & $reportScriptPath -ProjectRoot $TestDrive -TelemetryPath '.mastermind/query-telemetry.csv' -Days 2 -ReferenceDate '2026-04-10T23:59:59' -EmitJson | ConvertFrom-Json

            $report.overall.queries | Should -Be 3
            $report.from_date | Should -Be '2026-04-09'
            $report.to_date | Should -Be '2026-04-10'
            $report.daily.Count | Should -Be 2
            ($report.daily | Where-Object { $_.day -eq '2026-04-10' } | Select-Object -First 1).queries | Should -Be 2
            ($report.daily | Where-Object { $_.day -eq '2026-04-10' } | Select-Object -First 1).rag_benefit_index | Should -BeGreaterThan 0
            $report.overall.transparency_block_rate | Should -BeGreaterThan 0
            ($report.daily | Where-Object { $_.day -eq '2026-04-10' } | Select-Object -First 1).transparency_block_rate | Should -BeGreaterThan 0
            $report.overall.answer_success_proxy_rate | Should -BeGreaterThan 0
            $report.overall.retry_penalty_avg | Should -BeGreaterThan -1
            $report.no_result_rate_by_query_type.Count | Should -BeGreaterThan 0
            $report.by_workflow_phase.Count | Should -Be 3
            $report.rag_benefit_delta_7d.delta | Should -BeGreaterThan -100
        }
        finally {
            Pop-Location
        }
    }
}
