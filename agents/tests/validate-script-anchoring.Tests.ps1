Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'validate-script-anchoring.ps1' {
    BeforeAll {
        $script:validateScriptPath = 'c:\Repos\MartousHome\.github\agents\validate-script-anchoring.ps1'
        $script:requiredExtensionSkillPath = 'c:\Repos\MartousHome\.mastermind\skills\orchestrator-extensions\SKILL.md'
        $script:requiredExtensionSkillCreatedByTest = $false

        if (-not (Test-Path -Path $script:requiredExtensionSkillPath)) {
            New-Item -ItemType Directory -Path (Split-Path -Path $script:requiredExtensionSkillPath -Parent) -Force | Out-Null
            Set-Content -Path $script:requiredExtensionSkillPath -Value '# test fixture: required extension skill' -Encoding UTF8
            $script:requiredExtensionSkillCreatedByTest = $true
        }
    }

    AfterAll {
        if ($script:requiredExtensionSkillCreatedByTest -and (Test-Path -Path $script:requiredExtensionSkillPath)) {
            Remove-Item -Path $script:requiredExtensionSkillPath -Force
        }
    }

    It 'returns valid summary contract' {
        $result = & $script:validateScriptPath -ProjectRoot 'c:\Repos\MartousHome' -EmitJson | ConvertFrom-Json

        [string]$result.status | Should -Match '^(pass|fail)$'
        ($result.succeeded -is [bool]) | Should -Be $true

        (($result.counts.missing_scripts -is [int]) -or ($result.counts.missing_scripts -is [long])) | Should -Be $true
        [int]$result.counts.missing_scripts | Should -Not -BeLessThan 0

        (($result.counts.unknown_skill_references -is [int]) -or ($result.counts.unknown_skill_references -is [long])) | Should -Be $true
        [int]$result.counts.unknown_skill_references | Should -Not -BeLessThan 0

        (($result.counts.evaluated_scripts -is [int]) -or ($result.counts.evaluated_scripts -is [long])) | Should -Be $true
        [int]$result.counts.evaluated_scripts | Should -Not -BeLessThan 0

        ($result.anchored_scripts -is [System.Collections.IEnumerable]) | Should -Be $true
    }

    It 'anchors build-rag-graph script to implementation stage' {
        $result = & $script:validateScriptPath -ProjectRoot 'c:\Repos\MartousHome' -EmitJson | ConvertFrom-Json

        $match = @($result.anchored_scripts | Where-Object { $_.script_path -eq '.github/agents/build-rag-graph.ps1' })
        @($match).Count | Should -Be 1
        [string]$match[0].pipeline_stage | Should -Be 'implementation'
        (@($match[0].skills) -join ',') | Should -Match 'rag-repeatable-ops'
    }

    It 'produces identical ordering of summary arrays across two consecutive runs' {
        $run1 = & $script:validateScriptPath -ProjectRoot 'c:\Repos\MartousHome' -EmitJson | ConvertFrom-Json
        $run2 = & $script:validateScriptPath -ProjectRoot 'c:\Repos\MartousHome' -EmitJson | ConvertFrom-Json

        ($run1.missing_scripts -join ',') | Should -Be ($run2.missing_scripts -join ',')
        (@($run1.unknown_skill_references | ForEach-Object { "$($_.script_path):$($_.skill_name)" }) -join ',') | Should -Be (@($run2.unknown_skill_references | ForEach-Object { "$($_.script_path):$($_.skill_name)" }) -join ',')
        (@($run1.policy_violations | ForEach-Object { $_.code }) -join ',') | Should -Be (@($run2.policy_violations | ForEach-Object { $_.code }) -join ',')
        (@($run1.anchored_scripts | ForEach-Object { $_.script_path }) -join ',') | Should -Be (@($run2.anchored_scripts | ForEach-Object { $_.script_path }) -join ',')
    }

    It 'returns FAIL with R2 policy_violation when .mastermind/agents/domain-orchestrator.agent.md exists' {
        $duplicatePath = Join-Path 'c:\Repos\MartousHome' '.mastermind\agents\domain-orchestrator.agent.md'
        New-Item -ItemType Directory -Path (Split-Path $duplicatePath) -Force | Out-Null
        New-Item -ItemType File -Path $duplicatePath -Force | Out-Null
        try {
            $result = & $script:validateScriptPath -ProjectRoot 'c:\Repos\MartousHome' -EmitJson | ConvertFrom-Json
            [string]$result.status | Should -Be 'fail'
            [int]$result.counts.policy_violations | Should -BeGreaterThan 0
            $r2Violations = @($result.policy_violations | Where-Object { $_.code -eq 'R2' })
            @($r2Violations).Count | Should -Be 1
        }
        finally {
            if (Test-Path $duplicatePath) { Remove-Item $duplicatePath -Force }
        }
    }

    It 'includes complexity_metrics summary with non-negative numeric buckets for agents and skills' {
        $result = & $script:validateScriptPath -ProjectRoot 'c:\Repos\MartousHome' -EmitJson | ConvertFrom-Json

        $metrics = $result.complexity_metrics
        ($null -ne $metrics) | Should -Be $true

        foreach ($scopeName in @('agents', 'skills')) {
            $scopeMetrics = $metrics.$scopeName
            ($null -ne $scopeMetrics) | Should -Be $true

            foreach ($fieldName in @('total_files', 'green', 'yellow', 'red')) {
                ($scopeMetrics.PSObject.Properties.Name -contains $fieldName) | Should -Be $true
                ((($scopeMetrics.$fieldName -is [int]) -or ($scopeMetrics.$fieldName -is [long]))) | Should -Be $true
                [int64]$scopeMetrics.$fieldName | Should -Not -BeLessThan 0
            }
        }
    }
}
