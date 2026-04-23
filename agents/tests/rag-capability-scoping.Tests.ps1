Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'RAG capability scoping' {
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

    It 'creates separate capability nodes per domain for the same base capability' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\components' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\Martous\WizardSession' -Force | Out-Null

            Set-Content -Path '.\martous-front\src\wizard\components\WizardAgent.ts' -Value @(
                'export function runWizardFlow(): string {'
                "    return 'workflow automation pipeline agent';"
                '}'
            )

            Set-Content -Path '.\Martous\WizardSession\WorkflowAgent.cs' -Value @(
                'namespace Martous.WizardSession;'
                'public static class WorkflowAgent {'
                '    public static string Run() => "workflow automation pipeline agent";'
                '}'
            )

            & $buildScriptPath -ProjectRoot $TestDrive -OutputDir '.mastermind' | Out-Null
            $graph = Get-Content '.\.mastermind\graph.json' -Raw | ConvertFrom-Json

            $wizardCapabilityId = 'capability:wizard:workflow-automation'
            $wizardSessionCapabilityId = 'capability:wizardsession:workflow-automation'
            $wizardSummaryId = 'summary:file:martous-front/src/wizard/components/WizardAgent.ts'
            $wizardSessionSummaryId = 'summary:file:Martous/WizardSession/WorkflowAgent.cs'

            $wizardCapabilityNode = @($graph.nodes | Where-Object { $_.id -eq $wizardCapabilityId -and $_.type -eq 'business_capability' })
            $wizardSessionCapabilityNode = @($graph.nodes | Where-Object { $_.id -eq $wizardSessionCapabilityId -and $_.type -eq 'business_capability' })

            $wizardEdge = @($graph.edges | Where-Object {
                    $_.from -eq $wizardSummaryId -and $_.relation -eq 'supports_capability' -and $_.to -eq $wizardCapabilityId
                })
            $wizardSessionEdge = @($graph.edges | Where-Object {
                    $_.from -eq $wizardSessionSummaryId -and $_.relation -eq 'supports_capability' -and $_.to -eq $wizardSessionCapabilityId
                })

            $wizardCapabilityNode.Count | Should -Be 1
            $wizardSessionCapabilityNode.Count | Should -Be 1
            $wizardEdge.Count | Should -Be 1
            $wizardSessionEdge.Count | Should -Be 1

            @($wizardEdge[0].to, $wizardSessionEdge[0].to | Select-Object -Unique).Count | Should -Be 2
        }
        finally {
            Pop-Location
        }
    }
}
