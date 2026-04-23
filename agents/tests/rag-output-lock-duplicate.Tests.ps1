Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'RAG output lock and duplicate gates' {
    BeforeAll {
        $scriptPath = Join-Path $PSScriptRoot '..\rag\rag-output.ps1'
        . $scriptPath

        function Get-Tokens {
            param([string]$Text)

            if ([string]::IsNullOrWhiteSpace($Text)) {
                return @()
            }

            $tokens = @($Text.ToLowerInvariant().Split(@(' ', "`t", "`r", "`n"), [System.StringSplitOptions]::RemoveEmptyEntries))
            return $tokens
        }

        function New-NodeListWithDuplicateId {
            $nodes = New-Object System.Collections.Generic.List[object]
            $nodes.Add([PSCustomObject]@{ id = 'node-1'; type = 'feature'; title = 'Title A'; text = 'Alpha text'; domain = 'wizard'; tags = @('alpha') })
            $nodes.Add([PSCustomObject]@{ id = 'node-1'; type = 'feature'; title = 'Title A dup'; text = 'Alpha text duplicate'; domain = 'wizard'; tags = @('alpha') })
            $nodes.Add([PSCustomObject]@{ id = 'node-2'; type = 'feature'; title = 'Title B'; text = 'Beta text'; domain = 'wizard'; tags = @('beta') })
            return $nodes
        }

        function New-EdgeListWithDuplicateKey {
            $edges = New-Object System.Collections.Generic.List[object]
            $edges.Add([PSCustomObject]@{ from = 'node-1'; relation = 'relates_to'; to = 'node-2' })
            $edges.Add([PSCustomObject]@{ from = 'node-1'; relation = 'relates_to'; to = 'node-2' })
            $edges.Add([PSCustomObject]@{ from = 'node-2'; relation = 'depends_on'; to = 'node-1' })
            return $edges
        }
    }
    It 'deduplicates nodes by id and keeps graph.node_count consistent with unique nodes' {
        Push-Location $TestDrive
        try {
            $outputDir = Join-Path $TestDrive 'rag-out'
            New-Item -ItemType Directory -Path $outputDir -Force | Out-Null

            $nodes = New-NodeListWithDuplicateId
            $edges = New-EdgeListWithDuplicateKey
            $paths = Write-RagOutputs -ResolvedOutputDir $outputDir -ResolvedRoot $TestDrive -Nodes $nodes -Edges $edges -TokenIndex @{}

            $graph = Get-Content -Path $paths.graphPath -Raw | ConvertFrom-Json
            $nodesLines = @(
                Get-Content -Path $paths.nodesPath |
                    Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
            )

            $uniqueNodeCount = 2
            $graph.node_count | Should -Be $uniqueNodeCount
            $nodesLines.Count | Should -Be $uniqueNodeCount
            ($graph.nodes | Select-Object -ExpandProperty id -Unique).Count | Should -Be $uniqueNodeCount
        }
        finally {
            Pop-Location
        }
    }

    It 'deduplicates edges by from|relation|to for graph.edge_count and edges.jsonl' {
        Push-Location $TestDrive
        try {
            $outputDir = Join-Path $TestDrive 'rag-out'
            New-Item -ItemType Directory -Path $outputDir -Force | Out-Null

            $nodes = New-NodeListWithDuplicateId
            $edges = New-EdgeListWithDuplicateKey
            $paths = Write-RagOutputs -ResolvedOutputDir $outputDir -ResolvedRoot $TestDrive -Nodes $nodes -Edges $edges -TokenIndex @{}

            $graph = Get-Content -Path $paths.graphPath -Raw | ConvertFrom-Json
            $edgeObjects = @(
                Get-Content -Path $paths.edgesPath |
                    Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
                    ForEach-Object { $_ | ConvertFrom-Json }
            )

            $edgeKeys = @(
                $edgeObjects |
                    ForEach-Object { "$($_.from)|$($_.relation)|$($_.to)" }
            )

            $graph.edge_count | Should -Be 2
            $edgeObjects.Count | Should -Be 2
            ($edgeKeys | Select-Object -Unique).Count | Should -Be $edgeObjects.Count
        }
        finally {
            Pop-Location
        }
    }

    It 'releases output lock after Write-RagOutputs completes' {
        Push-Location $TestDrive
        try {
            $outputDir = Join-Path $TestDrive 'rag-out'
            New-Item -ItemType Directory -Path $outputDir -Force | Out-Null

            $nodes = New-NodeListWithDuplicateId
            $edges = New-EdgeListWithDuplicateKey
            Write-RagOutputs -ResolvedOutputDir $outputDir -ResolvedRoot $TestDrive -Nodes $nodes -Edges $edges -TokenIndex @{} | Out-Null

            $lockPath = Join-Path $outputDir '.write.lock'
            (Test-Path -LiteralPath $lockPath) | Should -Be $false
        }
        finally {
            Pop-Location
        }
    }

    It 'releases output lock even when temp file cleanup throws' {
        Push-Location $TestDrive
        try {
            $outputDir = Join-Path $TestDrive 'rag-out-cleanup-failure'
            New-Item -ItemType Directory -Path $outputDir -Force | Out-Null

            $nodes = New-NodeListWithDuplicateId
            $edges = New-EdgeListWithDuplicateKey
            $expectedNodesPath = Join-Path $outputDir 'nodes.jsonl'
            $expectedTempPath = Join-Path $outputDir 'nodes.jsonl.tmp-cleanup-failure'
            $lockPath = Join-Path $outputDir '.write.lock'

            Mock Write-RagFileAtomically {
                $TempPaths.Add($expectedTempPath) | Out-Null
                Set-Content -LiteralPath $expectedTempPath -Value 'leftover-temp' -NoNewline
                throw 'Simulated write failure that leaves a temp file behind.'
            } -ParameterFilter { $TargetPath -eq $expectedNodesPath }

            Mock Remove-Item {
                throw ([System.IO.IOException]::new('Simulated cleanup failure for temp file.'))
            } -ParameterFilter { $LiteralPath -eq $expectedTempPath }

            { Write-RagOutputs -ResolvedOutputDir $outputDir -ResolvedRoot $TestDrive -Nodes $nodes -Edges $edges -TokenIndex @{} } | Should -Throw 'Simulated cleanup failure for temp file.'

            Assert-MockCalled Remove-Item -Times 1 -Exactly -ParameterFilter { $LiteralPath -eq $expectedTempPath }
            (Test-Path -LiteralPath $lockPath) | Should -Be $false
        }
        finally {
            Pop-Location
        }
    }

    It 'does not throw when removing a released lock file fails with an IO busy-file error' {
        Push-Location $TestDrive
        try {
            $outputDir = Join-Path $TestDrive 'rag-out'
            New-Item -ItemType Directory -Path $outputDir -Force | Out-Null

            $lockPath = Join-Path $outputDir '.write.lock'
            $lockHandle = Acquire-RagOutputWriteLock -ResolvedOutputDir $outputDir -TimeoutMs 50 -RetryDelayMs 1

            Mock Remove-Item {
                throw ([System.IO.IOException]::new('The process cannot access the file because it is being used by another process.'))
            } -ParameterFilter { $LiteralPath -eq $lockPath }

            { Release-RagOutputWriteLock -LockHandle $lockHandle } | Should -Not -Throw
            Assert-MockCalled Remove-Item -Times 1 -Exactly -ParameterFilter { $LiteralPath -eq $lockPath }
        }
        finally {
            Pop-Location
        }
    }

    It 'does not leave temporary output artifacts after Write-RagOutputs completes' {
        Push-Location $TestDrive
        try {
            $outputDir = Join-Path $TestDrive 'rag-out'
            New-Item -ItemType Directory -Path $outputDir -Force | Out-Null

            $nodes = New-NodeListWithDuplicateId
            $edges = New-EdgeListWithDuplicateKey
            $paths = Write-RagOutputs -ResolvedOutputDir $outputDir -ResolvedRoot $TestDrive -Nodes $nodes -Edges $edges -TokenIndex @{}

            (Test-Path -LiteralPath $paths.nodesPath) | Should -Be $true
            (Test-Path -LiteralPath $paths.edgesPath) | Should -Be $true
            (Test-Path -LiteralPath $paths.graphPath) | Should -Be $true
            (Test-Path -LiteralPath $paths.tokenIndexPath) | Should -Be $true
            @(Get-ChildItem -Path $outputDir -Filter '*.tmp-*' -File).Count | Should -Be 0
        }
        finally {
            Pop-Location
        }
    }

    It 'includes timeout metadata in lock acquisition exception' {
        Push-Location $TestDrive
        try {
            $outputDir = Join-Path $TestDrive 'rag-out'
            New-Item -ItemType Directory -Path $outputDir -Force | Out-Null

            $lockPath = Join-Path $outputDir '.write.lock'
            $lockStream = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
            try {
                try {
                    Acquire-RagOutputWriteLock -ResolvedOutputDir $outputDir -TimeoutMs 10 -RetryDelayMs 1 | Out-Null
                    throw 'Expected lock acquisition timeout was not thrown.'
                }
                catch {
                    [string]$_.Exception.Message | Should -Match 'Timeout while acquiring RAG output write lock:'
                    [string]$_.Exception.Message | Should -Match 'path=.*\.write\.lock'
                    [string]$_.Exception.Message | Should -Match 'timeout_ms=10'
                    [string]$_.Exception.Message | Should -Match 'retry_delay_ms=1'
                    [string]$_.Exception.Message | Should -Match 'lock_metadata='
                }
            }
            finally {
                $lockStream.Dispose()
            }
        }
        finally {
            Pop-Location
        }
    }
}
