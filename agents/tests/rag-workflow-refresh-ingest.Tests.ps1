Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'RAG workflow refresh ingest scripts' {
    BeforeAll {
        $artifactPathsSource = 'c:\Repos\MartousHome\.mastermind\config\artifact-paths.json'
    }

    BeforeEach {
        $configDir = Join-Path $TestDrive '.mastermind\config'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        Copy-Item -Path $artifactPathsSource -Destination (Join-Path $configDir 'artifact-paths.json') -Force
    }

    It 'rag-ingest-decision writes normalized id and metadata file' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag\decisions' -Force | Out-Null

            $result = & 'c:\Repos\MartousHome\.github\agents\rag\rag-ingest-decision.ps1' -ProjectRoot $TestDrive -Id 'Split Panel @ 1' -Title 'Split panel' -Summary 'decision' -Domain 'wizard' -RefreshRag:$false -EmitJson | ConvertFrom-Json
            $saved = Get-Content ([string]$result.file) -Raw | ConvertFrom-Json

            $result.decision_id | Should -Be 'split-panel-1'
            $saved.domain | Should -Be 'wizard'
        }
        finally {
            Pop-Location
        }
    }

    It 'rag-ingest-decision refreshes rag with normalized changed path' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag\decisions' -Force | Out-Null
            Set-Content -Path '.\build-rag-graph.ps1' -Value @(
                'param([string]$ProjectRoot, [string]$OutputDir, [switch]$Incremental, [string[]]$ChangedPaths, [switch]$EmitJson)'
                'Set-Content -Path ''.\rag-refresh.changedpaths'' -Value ($ChangedPaths -join '';'')'
                'if ($EmitJson) {'
                '  [PSCustomObject]@{ mode = "incremental"; changed = 1; node_count = 1; edge_count = 0 } | ConvertTo-Json -Depth 4'
                '}'
            )

            $result = & 'c:\Repos\MartousHome\.github\agents\rag\rag-ingest-decision.ps1' -ProjectRoot $TestDrive -Id 'Pester CLI Compatibility' -Title 'Pester CLI Compatibility' -Summary 'decision' -Domain 'agents' -RagBuildScriptPath '.\build-rag-graph.ps1' -RagOutputDir '.mastermind' -EmitJson | ConvertFrom-Json
            $changedPaths = (Get-Content '.\rag-refresh.changedpaths' -Raw).Trim()

            $result.refresh_rag | Should -Be 'PASS'
            $changedPaths | Should -Be '.mastermind/decisions/pester-cli-compatibility.json'
        }
        finally {
            Pop-Location
        }
    }
}
