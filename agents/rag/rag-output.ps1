Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-RagOutputLockMetadata {
    param([string]$LockPath)

    if (-not (Test-Path -LiteralPath $LockPath)) {
        return 'unavailable'
    }

    try {
        return [string](Get-Content -LiteralPath $LockPath -Raw -ErrorAction Stop)
    }
    catch {
        return 'unavailable'
    }
}

function Acquire-RagOutputWriteLock {
    param(
        [string]$ResolvedOutputDir,
        [int]$TimeoutMs = 5000,
        [int]$RetryDelayMs = 75
    )

    $lockPath = Join-Path $ResolvedOutputDir '.write.lock'
    $startedAt = [DateTime]::UtcNow
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    $attempts = 0

    while ($true) {
        $attempts += 1
        try {
            $stream = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
            $stream.SetLength(0)
            $metadata = "pid=$PID;utc=$([DateTime]::UtcNow.ToString('o'))"
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($metadata)
            $stream.Write($bytes, 0, $bytes.Length)
            $stream.Flush()

            $waitMs = [int][Math]::Round(([DateTime]::UtcNow - $startedAt).TotalMilliseconds, 0)

            return [PSCustomObject]@{
                path = $lockPath
                stream = $stream
                wait_ms = $waitMs
                retry_delay_ms = $RetryDelayMs
                timeout_ms = $TimeoutMs
                attempts = $attempts
            }
        }
        catch [System.IO.IOException] {
            if ([DateTime]::UtcNow -ge $deadline) {
                $waitMs = [int][Math]::Round(([DateTime]::UtcNow - $startedAt).TotalMilliseconds, 0)
                $lockMetadata = Get-RagOutputLockMetadata -LockPath $lockPath
                throw ("Timeout while acquiring RAG output write lock: path={0}; timeout_ms={1}; retry_delay_ms={2}; waited_ms={3}; attempts={4}; pid={5}; lock_metadata={6}" -f $lockPath, $TimeoutMs, $RetryDelayMs, $waitMs, $attempts, $PID, $lockMetadata)
            }

            Start-Sleep -Milliseconds $RetryDelayMs
        }
    }
}

function Release-RagOutputWriteLock {
    param([object]$LockHandle)

    if ($null -eq $LockHandle) {
        return
    }

    if ($null -ne $LockHandle.stream) {
        $LockHandle.stream.Dispose()
    }

    if (-not [string]::IsNullOrWhiteSpace([string]$LockHandle.path) -and (Test-Path -LiteralPath $LockHandle.path)) {
        try {
            Remove-Item -LiteralPath $LockHandle.path -Force -ErrorAction Stop
        }
        catch [System.IO.IOException] {
            return
        }
        catch [System.UnauthorizedAccessException] {
            return
        }
    }
}

function Build-TokenIndex {
    param([System.Collections.Generic.List[object]]$Nodes)

    $tokenIndex = @{}
    foreach ($node in $Nodes) {
        $tokenSource = @(
            $node.id,
            $node.type,
            $node.title,
            $node.text,
            $node.domain,
            ($node.tags -join ' ')
        ) -join ' '

        $tokens = Get-Tokens -Text $tokenSource
        foreach ($token in $tokens) {
            if (-not $tokenIndex.ContainsKey($token)) {
                $tokenIndex[$token] = New-Object System.Collections.Generic.List[string]
            }

            if (-not $tokenIndex[$token].Contains($node.id)) {
                $tokenIndex[$token].Add($node.id)
            }
        }
    }

    return $tokenIndex
}

function New-RagTempFilePath {
    param([string]$TargetPath)

    $fileName = [System.IO.Path]::GetFileName($TargetPath)
    $directory = [System.IO.Path]::GetDirectoryName($TargetPath)
    return [System.IO.Path]::Combine($directory, ('{0}.tmp-{1}' -f $fileName, [Guid]::NewGuid().ToString('N')))
}

function Write-RagFileAtomically {
    param(
        [string]$TargetPath,
        [string]$Payload,
        [System.Collections.Generic.List[string]]$TempPaths
    )

    $tempPath = New-RagTempFilePath -TargetPath $TargetPath
    $TempPaths.Add($tempPath) | Out-Null

    $writer = New-Object System.IO.StreamWriter($tempPath, $false, (New-Object System.Text.UTF8Encoding($false)))
    try {
        $writer.Write($Payload)
    }
    finally {
        $writer.Dispose()
    }

    if (Test-Path -LiteralPath $TargetPath) {
        # PowerShell 5.1 (.NET Framework) has no File.Move(source, dest, overwrite) overload.
        [System.IO.File]::Copy($tempPath, $TargetPath, $true)
        Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
    }
    else {
        [System.IO.File]::Move($tempPath, $TargetPath)
    }

    $TempPaths.Remove($tempPath) | Out-Null
}

function Write-RagOutputs {
    param(
        [string]$ResolvedOutputDir,
        [string]$ResolvedRoot,
        [System.Collections.Generic.List[object]]$Nodes,
        [System.Collections.Generic.List[object]]$Edges,
        [hashtable]$TokenIndex
    )

    $nodesPath = Join-Path $ResolvedOutputDir 'nodes.jsonl'
    $edgesPath = Join-Path $ResolvedOutputDir 'edges.jsonl'
    $graphPath = Join-Path $ResolvedOutputDir 'graph.json'
    $tokenIndexPath = Join-Path $ResolvedOutputDir 'token-index.json'

    $lockHandle = Acquire-RagOutputWriteLock -ResolvedOutputDir $ResolvedOutputDir
    $tempPaths = New-Object System.Collections.Generic.List[string]

    try {
        $seenNodeIds = New-Object System.Collections.Generic.HashSet[string]
        $deduplicatedNodes = New-Object System.Collections.Generic.List[object]
        foreach ($node in $Nodes) {
            $nodeId = [string]$node.id
            if ($seenNodeIds.Add($nodeId)) {
                $deduplicatedNodes.Add($node)
            }
        }

        $nodePayload = @(
            foreach ($node in $deduplicatedNodes) {
                $node | ConvertTo-Json -Depth 8 -Compress
            }
        ) -join [Environment]::NewLine

        $seenEdgeKeys = New-Object System.Collections.Generic.HashSet[string]
        $deduplicatedEdges = New-Object System.Collections.Generic.List[object]
        foreach ($edge in $Edges) {
            $edgeKey = "$($edge.from)|$($edge.relation)|$($edge.to)"
            if ($seenEdgeKeys.Add($edgeKey)) {
                $deduplicatedEdges.Add($edge)
            }
        }

        $edgePayload = @(
            foreach ($edge in $deduplicatedEdges) {
                $edge | ConvertTo-Json -Depth 6 -Compress
            }
        ) -join [Environment]::NewLine

        $deduplicatedTokenIndex = Build-TokenIndex -Nodes $deduplicatedNodes

        $graphObject = [PSCustomObject]@{
            generated_at = (Get-Date).ToString('s')
            project_root = $ResolvedRoot.Replace('\\', '/')
            node_count = $deduplicatedNodes.Count
            edge_count = $deduplicatedEdges.Count
            nodes = $deduplicatedNodes
            edges = $deduplicatedEdges
        }

        Write-RagFileAtomically -TargetPath $nodesPath -Payload $nodePayload -TempPaths $tempPaths
        Write-RagFileAtomically -TargetPath $edgesPath -Payload $edgePayload -TempPaths $tempPaths
        Write-RagFileAtomically -TargetPath $graphPath -Payload ($graphObject | ConvertTo-Json -Depth 10) -TempPaths $tempPaths
        Write-RagFileAtomically -TargetPath $tokenIndexPath -Payload ($deduplicatedTokenIndex | ConvertTo-Json -Depth 8) -TempPaths $tempPaths

        return [PSCustomObject]@{
            nodesPath = $nodesPath
            edgesPath = $edgesPath
            graphPath = $graphPath
            tokenIndexPath = $tokenIndexPath
        }
    }
    finally {
        try {
            foreach ($tempPath in @($tempPaths)) {
                if (Test-Path -LiteralPath $tempPath) {
                    Remove-Item -LiteralPath $tempPath -Force -ErrorAction Stop
                }
            }
        }
        finally {
            Release-RagOutputWriteLock -LockHandle $lockHandle
        }
    }
}

function New-BuildResult {
    param(
        [string]$ResolvedOutputDir,
        [string]$ResolvedRoot,
        [int]$NodeCount,
        [int]$EdgeCount,
        [object]$Paths
    )

    return [PSCustomObject]@{
        output_dir = $ResolvedOutputDir.Replace('\\', '/')
        node_count = $NodeCount
        edge_count = $EdgeCount
        files = @(
            (To-RelativePath -Root $ResolvedRoot -Path $Paths.nodesPath),
            (To-RelativePath -Root $ResolvedRoot -Path $Paths.edgesPath),
            (To-RelativePath -Root $ResolvedRoot -Path $Paths.graphPath),
            (To-RelativePath -Root $ResolvedRoot -Path $Paths.tokenIndexPath)
        )
    }
}
