Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'report-rag-trend-history.ps1' {
    BeforeAll {
        $scriptPath = Join-Path $PSScriptRoot '..\report-rag-trend-history.ps1'
    }

    It 'skips malformed history rows and still emits json' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.mastermind' -Force | Out-Null
            Set-Content -Path '.\.mastermind\rag-trend-history.csv' -Value @(
                'timestamp,window_days,queries,avg_usefulness,answer_success_proxy_rate,freshness_hit_rate,decision_grounding_rate,context_waste_ratio,rag_benefit_index,quality_status,quality_blockers',
                '2026-04-18T08:00:00,7,10,61.5,71.25,80.0,77.0,18.0,63.2,yellow,old blocker',
                '2026-04-19T08:00:00,PASS,11,62.0,72.0,81.0,78.0,17.0,64.0,red,broken row',
                '2026-04-20T08:00:00,7,12,65.0,75.0,84.0,79.5,16.0,68.3,green,'
            )

            { & $scriptPath -ProjectRoot . -HistoryPath '.mastermind/rag-trend-history.csv' -EmitJson | ConvertFrom-Json | Out-Null } | Should -Not -Throw
            $report = & $scriptPath -ProjectRoot . -HistoryPath '.mastermind/rag-trend-history.csv' -EmitJson | ConvertFrom-Json

            [string]$report.latest_snapshot.quality_status | Should -Be 'green'
            @($report.series).Count | Should -BeGreaterThan 1
        }
        finally {
            Pop-Location
        }
    }

    It 'fails when all history rows are invalid' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.mastermind' -Force | Out-Null
            Set-Content -Path '.\.mastermind\rag-trend-history.csv' -Value @(
                'timestamp,window_days,queries,avg_usefulness,answer_success_proxy_rate,freshness_hit_rate,decision_grounding_rate,context_waste_ratio,rag_benefit_index,quality_status,quality_blockers',
                '2026-04-18T08:00:00,PASS,10,61.5,71.25,80.0,77.0,18.0,63.2,yellow,broken 1',
                '2026-04-19T08:00:00,FAIL,11,62.0,72.0,81.0,78.0,17.0,64.0,red,broken 2'
            )

            try {
                & $scriptPath -ProjectRoot . -HistoryPath '.mastermind/rag-trend-history.csv' -EmitJson | Out-Null
                throw 'Expected exception was not thrown'
            }
            catch {
                $_.Exception.Message | Should -Match 'No valid history rows after validation'
            }
        }
        finally {
            Pop-Location
        }
    }
}