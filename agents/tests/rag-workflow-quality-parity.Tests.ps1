Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'RAG workflow quality parity' {
    BeforeAll {
        $script:buildScriptPath = 'c:\Repos\MartousHome\.github\agents\build-rag-graph.ps1'
        $script:validateQualityScriptPath = 'c:\Repos\MartousHome\.github\agents\validate-rag-quality.ps1'
        $script:artifactPathsSource = 'c:\Repos\MartousHome\.mastermind\config\artifact-paths.json'
        $script:projectPathsSource = 'c:\Repos\MartousHome\.mastermind\project-paths.json'

        function script:Initialize-RagQualityFixture {
            param([string]$RootPath)

            New-Item -ItemType Directory -Path (Join-Path $RootPath '.github\agents') -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $RootPath 'martous-front\src\wizard\tests') -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $RootPath 'martous-front\src\wizard\components') -Force | Out-Null

            Set-Content -Path (Join-Path $RootPath 'martous-front\src\wizard\tests\quality.feature') -Value @(
                'Feature: Wizard workflow quality',
                'Scenario: Build keeps workflow knowledge searchable'
            )

            Set-Content -Path (Join-Path $RootPath 'martous-front\src\wizard\components\QualityPanel.ts') -Value @(
                '// workflow automation and rag graph coverage for summaries',
                'export function buildWorkflowGraph() {',
                "    return 'workflow automation and rag graph';",
                '}'
            )
        }

        function script:Get-RagQualityValidation {
            param(
                [string]$RootPath,
                [string]$RagDir
            )

            return (& $script:validateQualityScriptPath -ProjectRoot $RootPath -RagDir $RagDir -EmitJson | ConvertFrom-Json)
        }

        function script:Assert-RagQualityContract {
            param([object]$Validation)

            foreach ($propertyName in @('status', 'metrics', 'severities', 'recommendation')) {
                ($null -ne $Validation.PSObject.Properties[$propertyName]) | Should -Be $true
            }

            (@('OK', 'WARN', 'BLOCK') -contains [string]$Validation.status) | Should -Be $true
            [string]::IsNullOrWhiteSpace([string]$Validation.recommendation) | Should -Be $false

            foreach ($metricName in @('feature_nodes', 'cap_count', 'max_fan_in', 'pct_under50')) {
                ($null -ne $Validation.metrics.PSObject.Properties[$metricName]) | Should -Be $true
                ($null -ne $Validation.severities.PSObject.Properties[$metricName]) | Should -Be $true
                (@('OK', 'WARN', 'BLOCK') -contains [string]$Validation.severities.$metricName) | Should -Be $true
            }
        }

        function script:Assert-RagQualityKeyPresenceParity {
            param(
                [object]$Baseline,
                [object]$Current
            )

            @('status', 'metrics', 'severities', 'recommendation') | ForEach-Object {
                ($null -ne $Baseline.PSObject.Properties[$_]) | Should -Be $true
                ($null -ne $Current.PSObject.Properties[$_]) | Should -Be $true
            }

            foreach ($metricName in @('feature_nodes', 'cap_count', 'max_fan_in', 'pct_under50')) {
                ($null -ne $Baseline.metrics.PSObject.Properties[$metricName]) | Should -Be $true
                ($null -ne $Current.metrics.PSObject.Properties[$metricName]) | Should -Be $true
                ($null -ne $Baseline.severities.PSObject.Properties[$metricName]) | Should -Be $true
                ($null -ne $Current.severities.PSObject.Properties[$metricName]) | Should -Be $true
            }
        }
    }

        BeforeEach {
            $configDir = Join-Path $TestDrive '.mastermind\config'
            New-Item -ItemType Directory -Path $configDir -Force | Out-Null
            Copy-Item -Path $script:artifactPathsSource -Destination (Join-Path $configDir 'artifact-paths.json') -Force
            Copy-Item -Path $script:projectPathsSource -Destination (Join-Path $TestDrive '.mastermind\project-paths.json') -Force
        }

    It 'validate-rag-quality emits full JSON contract with pinned metrics and severities' {
        Push-Location $TestDrive
        try {
            Initialize-RagQualityFixture -RootPath $TestDrive

            & $script:buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' | Out-Null
            $validation = Get-RagQualityValidation -RootPath $TestDrive -RagDir '.mastermind'

            Assert-RagQualityContract -Validation $validation
            $validation.metrics.feature_nodes | Should -BeGreaterThan 0
            $validation.metrics.cap_count | Should -BeGreaterThan 0
            $validation.metrics.max_fan_in | Should -BeGreaterThan 0
            ($validation.metrics.pct_under50 -ge 0) | Should -Be $true
        }
        finally {
            Pop-Location
        }
    }

    It 'validate-rag-quality keeps feature_nodes and base contract parity for full and selective builds' {
        Push-Location $TestDrive
        try {
            Initialize-RagQualityFixture -RootPath $TestDrive

            & $script:buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' | Out-Null
            $fullValidation = Get-RagQualityValidation -RootPath $TestDrive -RagDir '.mastermind'

            Set-Content -Path '.\martous-front\src\wizard\components\QualityPanel.ts' -Value @(
                '// workflow automation and rag graph coverage for selective rebuild',
                'export function buildWorkflowGraph() {',
                "    return 'workflow automation and rag graph refreshed';",
                '}'
            )

            & $script:buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' -PartialRebuildScope 'index-and-summaries' | Out-Null
            $selectiveValidation = Get-RagQualityValidation -RootPath $TestDrive -RagDir '.mastermind'

            Assert-RagQualityContract -Validation $fullValidation
            Assert-RagQualityContract -Validation $selectiveValidation
            Assert-RagQualityKeyPresenceParity -Baseline $fullValidation -Current $selectiveValidation
            $selectiveValidation.metrics.feature_nodes | Should -Be $fullValidation.metrics.feature_nodes
        }
        finally {
            Pop-Location
        }
    }

    It 'validate-rag-quality keeps feature_nodes and key metric severity parity for full and incremental builds' {
        Push-Location $TestDrive
        try {
            Initialize-RagQualityFixture -RootPath $TestDrive

            & $script:buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' | Out-Null
            $fullValidation = Get-RagQualityValidation -RootPath $TestDrive -RagDir '.mastermind'

            Set-Content -Path '.\martous-front\src\wizard\components\QualityPanel.ts' -Value @(
                '// workflow automation and rag graph coverage for incremental rebuild',
                'export function buildWorkflowGraph() {',
                "    return 'workflow automation and rag graph incrementally refreshed';",
                '}'
            )

            & $script:buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' -Incremental -ChangedPaths 'martous-front/src/wizard/components/QualityPanel.ts' | Out-Null
            $incrementalValidation = Get-RagQualityValidation -RootPath $TestDrive -RagDir '.mastermind'

            Assert-RagQualityContract -Validation $fullValidation
            Assert-RagQualityContract -Validation $incrementalValidation
            Assert-RagQualityKeyPresenceParity -Baseline $fullValidation -Current $incrementalValidation
            $incrementalValidation.metrics.feature_nodes | Should -Be $fullValidation.metrics.feature_nodes
        }
        finally {
            Pop-Location
        }
    }
}