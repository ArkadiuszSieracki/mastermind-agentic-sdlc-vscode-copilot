#Requires -Version 5.1
Describe 'Get-ArtifactPaths' {

    BeforeAll {
        $script:repoRoot = Split-Path $PSScriptRoot -Parent | Split-Path -Parent | Split-Path -Parent
        . (Join-Path $PSScriptRoot '..\get-artifact-paths.ps1')
    }

    It 'returns hashtable with all expected keys' {
        $paths = Get-ArtifactPaths -ProjectRoot $script:repoRoot
        $paths.Keys | Should -Contain 'workflow_metrics_log'
        $paths.Keys | Should -Contain 'workflow_summary_log'
        $paths.Keys | Should -Contain 'skill_preflight_gate_log'
        $paths.Keys | Should -Contain 'rag_trend_history'
        $paths.Keys | Should -Contain 'query_telemetry'
        $paths.Keys | Should -Contain 'requirement_capture_log'
        $paths.Keys | Should -Contain 'powershell_execution_history'
    }

    It 'default output_root resolves inside .mastermind' {
        $paths = Get-ArtifactPaths -ProjectRoot $script:repoRoot
        $paths['workflow_metrics_log'] | Should -Match '[\\/]\.mastermind[\\/]'
    }

    It 'MASTERMIND_OUTPUT_ROOT env var overrides output_root' {
        $env:MASTERMIND_OUTPUT_ROOT = 'C:\Temp\test-artifacts'
        try {
            # should throw because C:\Temp escapes repo root — path traversal guard
            { Get-ArtifactPaths -ProjectRoot $script:repoRoot } | Should -Throw
        } finally {
            Remove-Item Env:\MASTERMIND_OUTPUT_ROOT -ErrorAction SilentlyContinue
        }
    }

    It 'explicit OutputRoot param overrides env and JSON' {
        $custom = Join-Path $script:repoRoot '.mastermind\custom-out'
        $paths = Get-ArtifactPaths -ProjectRoot $script:repoRoot -OutputRoot $custom
        $paths['rag_trend_history'] | Should -Match 'custom-out'
    }

    It 'throws when artifact-paths.json missing' {
        { Get-ArtifactPaths -ProjectRoot 'C:\NonExistent' } | Should -Throw
    }
}
