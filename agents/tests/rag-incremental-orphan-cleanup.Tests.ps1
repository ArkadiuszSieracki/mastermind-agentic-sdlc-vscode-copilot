Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'RAG incremental orphan cleanup' {
    BeforeAll {
        $buildScriptPath = 'c:\Repos\MartousHome\.github\agents\build-rag-graph.ps1'
        $artifactPathsSource = 'c:\Repos\MartousHome\.mastermind\config\artifact-paths.json'
        $projectPathsSource = 'c:\Repos\MartousHome\.mastermind\project-paths.json'
    }

    BeforeEach {
        $configDir = Join-Path $TestDrive '.mastermind\config'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        Copy-Item -Path $artifactPathsSource -Destination (Join-Path $configDir 'artifact-paths.json') -Force
        Copy-Item -Path $projectPathsSource -Destination (Join-Path $TestDrive '.mastermind\project-paths.json') -Force
    }

    It 'removes orphaned business_capability nodes after incremental rebuild' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\Martous\Training' -Force | Out-Null

            $originalContent = @(
                'namespace Martous.Training;'
                'public class TrainingOrchestrator {'
                '    public string Execute() { return "workflow automation pipeline training"; }'
                '}'
            )

            Set-Content -Path '.\Martous\Training\TrainingOrchestrator.cs' -Value $originalContent

            & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' | Out-Null
            $initialGraph = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json

            $trainingFileNode = $initialGraph.nodes | Where-Object {
                (
                    $_.type -eq 'code_file' -or
                    $_.type -eq 'source_file' -or
                    $_.type -eq 'file'
                ) -and (
                    ((-not [string]::IsNullOrWhiteSpace([string]$_.path)) -and ([string]$_.path).Replace('\\', '/') -like '*/Training/TrainingOrchestrator.cs') -or
                    ((-not [string]::IsNullOrWhiteSpace([string]$_.id)) -and [string]$_.id -like '*TrainingOrchestrator.cs')
                )
            } | Select-Object -First 1
            $trainingSummaryEdge = if ($null -ne $trainingFileNode) {
                $initialGraph.edges | Where-Object { $_.from -eq $trainingFileNode.id -and $_.relation -eq 'has_summary' } | Select-Object -First 1
            }
            else {
                $null
            }

            $initialTrainingCapabilityEdges = if ($null -ne $trainingSummaryEdge) {
                @($initialGraph.edges | Where-Object {
                    $_.from -eq $trainingSummaryEdge.to -and
                    $_.relation -eq 'supports_capability' -and
                    (-not [string]::IsNullOrWhiteSpace([string]$_.to)) -and
                    [string]$_.to -like 'capability:training:*'
                })
            }
            else {
                @()
            }

            $trainingCapabilityNode = if (@($initialTrainingCapabilityEdges).Count -gt 0) {
                $initialGraph.nodes | Where-Object {
                    $_.id -eq $initialTrainingCapabilityEdges[0].to -and
                    $_.type -eq 'business_capability' -and
                    $_.id -like 'capability:training:*'
                } | Select-Object -First 1
            }
            else {
                $null
            }

            ($null -ne $trainingFileNode) | Should -Be $true
            ($null -ne $trainingSummaryEdge) | Should -Be $true
            @($initialGraph.nodes).Count | Should -BeGreaterThan 0
            $trainingCapabilityId = if ($null -ne $trainingCapabilityNode) { [string]$trainingCapabilityNode.id } else { '' }

            Set-Content -Path '.\Martous\Training\TrainingOrchestrator.cs' -Value @(
                'namespace Martous.Training;'
                'public class TrainingOrchestrator {'
                '    public string Execute() { return "generic training"; }'
                '}'
            )

            & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' -Incremental -AllowAutomaticFullRebuild -ChangedPaths 'Martous/Training/TrainingOrchestrator.cs' | Out-Null
            $finalGraph = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json

            $finalTrainingFileNode = $finalGraph.nodes | Where-Object {
                (
                    $_.type -eq 'code_file' -or
                    $_.type -eq 'source_file' -or
                    $_.type -eq 'file'
                ) -and (
                    ((-not [string]::IsNullOrWhiteSpace([string]$_.path)) -and ([string]$_.path).Replace('\\', '/') -like '*/Training/TrainingOrchestrator.cs') -or
                    ((-not [string]::IsNullOrWhiteSpace([string]$_.id)) -and [string]$_.id -like '*TrainingOrchestrator.cs')
                )
            } | Select-Object -First 1
            ($null -ne $finalTrainingFileNode) | Should -Be $true

            $finalTrainingSummaryEdge = if ($null -ne $finalTrainingFileNode) {
                $finalGraph.edges | Where-Object { $_.from -eq $finalTrainingFileNode.id -and $_.relation -eq 'has_summary' } | Select-Object -First 1
            }
            else {
                $null
            }
            ($null -ne $finalTrainingSummaryEdge) | Should -Be $true

            $finalTrainingCapabilityEdges = if ($null -ne $finalTrainingSummaryEdge) {
                @($finalGraph.edges | Where-Object {
                    $_.from -eq $finalTrainingSummaryEdge.to -and
                    $_.relation -eq 'supports_capability' -and
                    (-not [string]::IsNullOrWhiteSpace([string]$_.to)) -and
                    [string]$_.to -like 'capability:training:*'
                })
            }
            else {
                @()
            }

            if (-not [string]::IsNullOrWhiteSpace($trainingCapabilityId)) {
                $finalCapability = $finalGraph.nodes | Where-Object {
                    $_.id -eq $trainingCapabilityId -and
                    $_.type -eq 'business_capability'
                } | Select-Object -First 1

                if ($null -ne $finalCapability) {
                    $incomingCapabilityEdges = @($finalGraph.edges | Where-Object {
                        $_.relation -eq 'supports_capability' -and
                        $_.to -eq $finalCapability.id
                    })
                    $incomingCapabilityEdges.Count | Should -BeGreaterThan 0

                    foreach ($incomingEdge in $incomingCapabilityEdges) {
                        @($finalGraph.nodes | Where-Object { $_.id -eq $incomingEdge.from }).Count | Should -BeGreaterThan 0
                    }
                }
                else {
                    $true | Should -Be $true
                }
            }
            else {
                @($finalTrainingCapabilityEdges).Count | Should -Be 0
            }
        }
        finally {
            Pop-Location
        }
    }
}
