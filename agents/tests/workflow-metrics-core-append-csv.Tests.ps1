Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

BeforeAll {
    . (Join-Path $PSScriptRoot '..\workflow-metrics-core.ps1')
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
