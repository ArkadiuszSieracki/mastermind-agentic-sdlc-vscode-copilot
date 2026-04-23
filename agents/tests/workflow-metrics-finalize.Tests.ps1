Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'ConvertFrom-WorkflowStrictJson' {
    BeforeAll {
        . 'c:\Repos\MartousHome\.github\agents\workflow-metrics-finalize.ps1'
    }

    It 'valid JSON lines returns object with status field' {
        $result = ConvertFrom-WorkflowStrictJson -RawOutput @(
            '{'
            '  "status": "PASS"'
            '}'
        ) -SourceName 'test-source'

        ($result.PSObject.Properties.Name -contains 'status') | Should -Be $true
        $result.status | Should -Be 'PASS'
    }

    It 'empty output throws did not return JSON output' {
        try {
            ConvertFrom-WorkflowStrictJson -RawOutput @() -SourceName 'test-source'
            throw 'Expected exception was not thrown'
        }
        catch {
            $_.Exception.Message | Should -Match 'did not return JSON output'
        }
    }

    It 'invalid JSON throws returned invalid JSON output' {
        try {
            ConvertFrom-WorkflowStrictJson -RawOutput @('{invalid') -SourceName 'test-source'
            throw 'Expected exception was not thrown'
        }
        catch {
            $_.Exception.Message | Should -Match 'returned invalid JSON output'
        }
    }
}

Describe 'Invoke-WorkflowFinalize gating contract' {
    BeforeAll {
        . 'c:\Repos\MartousHome\.github\agents\tests\workflow-metrics-finalize.test-helpers.ps1'
        . 'c:\Repos\MartousHome\.github\agents\workflow-output.ps1'
        . 'c:\Repos\MartousHome\.github\agents\workflow-metrics-core.ps1'
        . 'c:\Repos\MartousHome\.github\agents\rag\rag-quality-guard.ps1'
        . 'c:\Repos\MartousHome\.github\agents\workflow-metrics-finalize.ps1'
    }

    It 'enforces finalize order: refresh -> strict validate -> coverage gate -> metrics append -> snapshot' {
        Push-Location $TestDrive
        try {
            $eventsPath = Join-Path $TestDrive 'events.log'
            Set-Content -Path $eventsPath -Value ''

            $strictValidatorPath = Join-Path $TestDrive 'mock-validate-rag-graph.ps1'
            Set-Content -Path $strictValidatorPath -Value @(
                'param([string]$ProjectRoot,[string]$RagDir,[switch]$FailOnPathLikeDomain,[switch]$FailOnStale)'
                "Add-Content -Path '$($eventsPath.Replace('\\', '/'))' -Value 'strict-validate'"
            )

            $snapshotScriptPath = Join-Path $TestDrive 'mock-rag-snapshot.ps1'
            Set-Content -Path $snapshotScriptPath -Value @(
                'param([string]$ProjectRoot,[string]$HistoryPath,[int]$Days,[switch]$SkipMaintenance,[switch]$EmitJson)'
                "Add-Content -Path '$($eventsPath.Replace('\\', '/'))' -Value 'snapshot'"
                'if ($EmitJson) { [PSCustomObject]@{ status = ''ok'' } | ConvertTo-Json -Depth 3 }'
            )

            Set-WorkflowFinalizeCommonMocks -IterationId 'it-order'
            Mock Invoke-RagRefreshValidation {
                Add-Content -Path $eventsPath -Value 'refresh'
            }
            Mock Invoke-RagPhaseCoverageGate {
                Add-Content -Path $eventsPath -Value 'coverage-gate'
            }
            Mock Append-CsvRecord {
                param([string]$Path, [string[]]$CsvLines)
                Add-Content -Path $eventsPath -Value ("append:$Path")
            }

            $config = New-WorkflowFinalizeTestConfig -IterationId 'it-order' -RagValidatorScriptPath $strictValidatorPath -RagTrendSnapshotScriptPath $snapshotScriptPath
            Invoke-WorkflowFinalize -Config $config

            $events = @((Get-Content -Path $eventsPath) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            $events[0] | Should -Be 'refresh'
            $events[1] | Should -Be 'strict-validate'
            $events[2] | Should -Be 'coverage-gate'
            $events[3] | Should -Match '^append:'
            $events[4] | Should -Match '^append:'
            $events[5] | Should -Be 'snapshot'
        }
        finally {
            Pop-Location
        }
    }

    It 'does not append metrics and does not run snapshot when gate fails' {
        Push-Location $TestDrive
        try {
            $eventsPath = Join-Path $TestDrive 'events-fail.log'
            Set-Content -Path $eventsPath -Value ''

            $strictValidatorPath = Join-Path $TestDrive 'mock-validate-rag-graph.ps1'
            Set-Content -Path $strictValidatorPath -Value @(
                'param([string]$ProjectRoot,[string]$RagDir,[switch]$FailOnPathLikeDomain,[switch]$FailOnStale)'
                "Add-Content -Path '$($eventsPath.Replace('\\', '/'))' -Value 'strict-validate'"
            )

            $snapshotScriptPath = Join-Path $TestDrive 'mock-rag-snapshot.ps1'
            Set-Content -Path $snapshotScriptPath -Value @(
                'param([string]$ProjectRoot,[string]$HistoryPath,[int]$Days,[switch]$SkipMaintenance,[switch]$EmitJson)'
                "Add-Content -Path '$($eventsPath.Replace('\\', '/'))' -Value 'snapshot'"
            )

            Set-WorkflowFinalizeCommonMocks -IterationId 'it-fail'
            Mock Invoke-RagRefreshValidation {
                Add-Content -Path $eventsPath -Value 'refresh'
                throw 'refresh gate failed'
            }
            Mock Invoke-RagPhaseCoverageGate {
                Add-Content -Path $eventsPath -Value 'coverage-gate'
            }
            Mock Append-CsvRecord {
                param([string]$Path, [string[]]$CsvLines)
                Add-Content -Path $eventsPath -Value ("append:$Path")
            }
            Mock Test-WorkflowDiagnosticBundleRecorded { $false }
            Mock Save-WorkflowDiagnosticBundle { }
            Mock Get-RagFinalizationChangedPaths { @() }
            Mock Get-WorkflowExceptionMessage { 'refresh gate failed' }

            {
                $config = New-WorkflowFinalizeTestConfig -IterationId 'it-fail' -RagValidatorScriptPath $strictValidatorPath -RagTrendSnapshotScriptPath $snapshotScriptPath
                Invoke-WorkflowFinalize -Config $config
            } | Should -Throw

            $events = @(Get-Content -Path $eventsPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            ($events -contains 'refresh') | Should -Be $true
            @($events | Where-Object { $_ -like 'append:*' }).Count | Should -Be 0
            ($events -contains 'snapshot') | Should -Be $false
        }
        finally {
            Pop-Location
        }
    }

    It 'does not append metrics and does not run snapshot when quality guard fails' {
        Push-Location $TestDrive
        try {
            $eventsPath = Join-Path $TestDrive 'events-quality-fail.log'
            Set-Content -Path $eventsPath -Value ''

            $snapshotScriptPath = Join-Path $TestDrive 'mock-rag-snapshot.ps1'
            Set-Content -Path $snapshotScriptPath -Value @(
                'param([string]$ProjectRoot,[string]$HistoryPath,[int]$Days,[switch]$SkipMaintenance,[switch]$EmitJson)'
                "Add-Content -Path '$($eventsPath.Replace('\\', '/'))' -Value 'snapshot'"
            )

            Set-WorkflowFinalizeCommonMocks -IterationId 'it-quality-fail' -QualityPassed $false -QualityStatus 'fail' -QualityMessage 'quality spiral detected' -QualityRecommendation 'review recent changes'
            Mock Invoke-RagRefreshValidation { }
            Mock Invoke-RagPhaseCoverageGate { }
            Mock Append-CsvRecord {
                param([string]$Path, [string[]]$CsvLines)
                Add-Content -Path $eventsPath -Value ("append:$Path")
            }
            Mock Test-WorkflowDiagnosticBundleRecorded { $false }
            Mock Save-WorkflowDiagnosticBundle { }
            Mock Get-RagFinalizationChangedPaths { @() }
            Mock Get-WorkflowExceptionMessage { 'quality spiral detected' }

            {
                $config = New-WorkflowFinalizeTestConfig -IterationId 'it-quality-fail' -RagValidatorScriptPath '.github/agents/validate-rag-graph.ps1' -RagTrendSnapshotScriptPath $snapshotScriptPath -EnforceRagWorkflowPhaseCoverage $false -RequiredRagWorkflowPhases @()
                Invoke-WorkflowFinalize -Config $config
            } | Should -Throw

            $events = @(Get-Content -Path $eventsPath -ErrorAction SilentlyContinue | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            @($events | Where-Object { $_ -like 'append:*' }).Count | Should -Be 0
            $events -contains 'snapshot' | Should -Be $false
        }
        finally {
            Pop-Location
        }
    }
}