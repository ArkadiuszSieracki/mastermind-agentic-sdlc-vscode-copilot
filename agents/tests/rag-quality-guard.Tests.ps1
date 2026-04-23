Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'Test-RagQualityGuard' {
    BeforeAll {
        . 'c:\Repos\MartousHome\.github\agents\rag\rag-quality-guard.ps1'
    }

    It 'uses .mastermind trend history by default when file exists' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.mastermind' -Force | Out-Null
            Set-Content -Path '.\.mastermind\rag-trend-history.csv' -Value @(
                'timestamp,quality_status,quality_blockers',
                '2026-04-21T10:00:00,PASS,'
            )

            $result = Test-RagQualityGuard -OutputMode 'silent'

            $result.last_status | Should -Be 'PASS'
            $result.passed | Should -Be $true
        }
        finally {
            Pop-Location
        }
    }

    It 'blocks on two consecutive BLOCK entries' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.mastermind' -Force | Out-Null
            Set-Content -Path '.\.mastermind\rag-trend-history.csv' -Value @(
                'timestamp,quality_status,quality_blockers',
                '2026-04-21T10:00:00,PASS,',
                '2026-04-21T10:05:00,BLOCK,feature_nodes:BLOCK',
                '2026-04-21T10:10:00,BLOCK,cap_count:BLOCK'
            )

            $result = Test-RagQualityGuard -OutputMode 'silent'

            $result.passed | Should -Be $false
            $result.status | Should -Be 'BLOCK'
            ($result.consecutive_block_count -ge 2) | Should -Be $true
        }
        finally {
            Pop-Location
        }
    }
}