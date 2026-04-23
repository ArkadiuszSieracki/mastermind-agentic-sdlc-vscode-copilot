Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'rag-incremental-core.ps1')
. (Join-Path $PSScriptRoot 'rag-incremental-workflow-refresh-paths.ps1')
. (Join-Path $PSScriptRoot '../../get-artifact-paths.ps1')

function Invoke-IncrementalRagBuild {
    param(
        [string]$ResolvedRoot,
        [string]$ResolvedOutputDir,
        [string[]]$SkillsRoots,
        [string[]]$AgentsRoots,
        [string]$DecisionsRoot,
        [string]$MetricsPath,
        [string]$SummaryPath,
        [string]$ChatLogPath,
        [string]$RequirementCapturePath,
        [string]$PowerShellExecutionHistoryPath,
        [string[]]$ChangedPaths
    )

    $nodesPath = Join-Path $ResolvedOutputDir 'nodes.jsonl'
    $edgesPath = Join-Path $ResolvedOutputDir 'edges.jsonl'

    if (-not (Test-Path $nodesPath) -or -not (Test-Path $edgesPath)) {
        return [PSCustomObject]@{ mode = 'fallback-full'; reason = 'missing-rag-files' }
    }

    $paths = if ($ChangedPaths -and $ChangedPaths.Count -gt 0) { @($ChangedPaths) } else { @(Get-ChangedPathsFromGit -ResolvedRoot $ResolvedRoot) }
    $paths = @($paths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.Replace('\\', '/') } | Select-Object -Unique)
    if ($paths.Count -eq 0) {
        return [PSCustomObject]@{ mode = 'noop'; reason = 'no-changes' }
    }

    foreach ($path in $paths) {
        if ($path -imatch '^.github/agents/rag/.*\.ps1$' -or $path -imatch '^.github/agents/build-rag-graph\.ps1$') {
            return [PSCustomObject]@{ mode = 'fallback-full'; reason = 'graph-engine-changed'; changed = $paths.Count }
        }
    }

    $workflowRefreshChangedPaths = Resolve-WorkflowRefreshChangedPaths -ResolvedRoot $ResolvedRoot

    $state = New-StateFromDisk -NodesPath $nodesPath -EdgesPath $edgesPath
    $rebuildDecisions = $false
    $rebuildWorkflow = $false

    foreach ($relative in $paths) {
        Remove-NodesForPath -State $state -Relative $relative
        $absolute = Join-Path $ResolvedRoot $relative

        if ($workflowRefreshChangedPaths -contains (Normalize-RelativePathForComparison -Path $relative)) {
            $rebuildWorkflow = $true
            $rebuildDecisions = $true
            continue
        }

        if ($relative -match '^\.mastermind/decisions/.*\.json$') {
            $rebuildDecisions = $true
            continue
        }

        if ($relative -match '^\.github/skills/.+/SKILL\.md$' -or $relative -match '^\.mastermind/skills/.+/SKILL\.md$') {
            foreach ($existing in @($state.nodes | Where-Object { $_.type -eq 'skill' -and $_.path -eq $relative })) {
                Remove-NodeById -State $state -NodeId $existing.id
            }

            if (Test-Path $absolute) {
                $raw = Get-Content -Path $absolute -Raw
                $frontMatter = Parse-FrontMatter -RawContent $raw
                $name = if ($frontMatter.ContainsKey('name')) { $frontMatter['name'] } else { [System.IO.Path]::GetFileName([System.IO.Path]::GetDirectoryName($absolute)) }
                $description = if ($frontMatter.ContainsKey('description')) { $frontMatter['description'] } else { '' }
                Add-Node -NodeMap $state.nodeMap -NodeList $state.nodes -Node (New-Node -Id "skill:$name" -Type 'skill' -Title $name -Text $description -Path $relative -Tags @('skill'))
            }

            continue
        }

        if ($relative -match '^\.github/agents/.+\.agent\.md$' -or $relative -match '^\.mastermind/agents/.+\.agent\.md$') {
            foreach ($existing in @($state.nodes | Where-Object { $_.type -eq 'agent' -and $_.path -eq $relative })) {
                Remove-NodeById -State $state -NodeId $existing.id
            }

            if (Test-Path $absolute) {
                $raw = Get-Content -Path $absolute -Raw
                $frontMatter = Parse-FrontMatter -RawContent $raw
                $name = if ($frontMatter.ContainsKey('name')) { $frontMatter['name'] } else { [System.IO.Path]::GetFileNameWithoutExtension([System.IO.Path]::GetFileName($absolute)) }
                $description = if ($frontMatter.ContainsKey('description')) { $frontMatter['description'] } else { '' }
                Add-Node -NodeMap $state.nodeMap -NodeList $state.nodes -Node (New-Node -Id "agent:$name" -Type 'agent' -Title $name -Text $description -Path $relative -Tags @('agent'))
            }

            continue
        }

        if ($relative -match '\.feature$') {
            if (Test-Path $absolute) {
                $domain = Get-DomainFromRelativePath -RelativePath $relative
                $title = [System.IO.Path]::GetFileNameWithoutExtension($relative)
                $firstLine = ''
                try { $firstLine = (Get-Content -Path $absolute -TotalCount 1) } catch { $firstLine = '' }
                $hash = Get-FileContentHash -Path $absolute
                $featureNode = New-Node -Id "feature:$relative" -Type 'feature' -Title $title -Text $firstLine -Domain $domain -Path $relative -Tags @('feature', 'bdd') -Metadata @{ hash = $hash }
                Add-Node -NodeMap $state.nodeMap -NodeList $state.nodes -Node $featureNode
                $domainId = "domain:$domain"
                Add-Node -NodeMap $state.nodeMap -NodeList $state.nodes -Node (New-Node -Id $domainId -Type 'domain' -Title $domain -Text 'Domain node' -Domain $domain)
                Add-Edge -EdgeList $state.edges -From $featureNode.id -Relation 'belongs_to_domain' -To $domainId
            }

            continue
        }

        $ext = [System.IO.Path]::GetExtension($relative).ToLowerInvariant()
        if (@('.ts', '.tsx', '.js', '.jsx', '.cs', '.py') -contains $ext) {
            if (-not (Test-Path $absolute)) { continue }

            $domain = Get-DomainFromRelativePath -RelativePath $relative
            $lines = Get-PhysicalLineCount -Path $absolute
            $hash = Get-FileContentHash -Path $absolute
            $fileNode = New-Node -Id "file:$relative" -Type 'code_file' -Title $relative -Text "ext=$ext lines=$lines" -Domain $domain -Path $relative -Tags @('code', $ext.TrimStart('.')) -Metadata @{ lines = $lines; extension = $ext; hash = $hash }
            Add-Node -NodeMap $state.nodeMap -NodeList $state.nodes -Node $fileNode
            $domainId = "domain:$domain"
            Add-Node -NodeMap $state.nodeMap -NodeList $state.nodes -Node (New-Node -Id $domainId -Type 'domain' -Title $domain -Text 'Domain node' -Domain $domain)
            Add-Edge -EdgeList $state.edges -From $fileNode.id -Relation 'belongs_to_domain' -To $domainId

            $summaryData = Get-FileSummaryData -AbsolutePath $absolute
            $summaryId = "summary:file:$relative"
            Add-Node -NodeMap $state.nodeMap -NodeList $state.nodes -Node (New-Node -Id $summaryId -Type 'file_summary' -Title $relative -Text $summaryData.summary -Domain $domain -Path $relative -Tags @('summary', 'code'))
            Add-Edge -EdgeList $state.edges -From $fileNode.id -Relation 'has_summary' -To $summaryId
            foreach ($capability in $summaryData.capabilities) {
                Ensure-CapabilityAndLink -State $state -Domain $domain -SourceId $summaryId -Capability $capability -Relation 'supports_capability'
            }

            Add-DependenciesForCodeNode -State $state -ResolvedRoot $ResolvedRoot -CodeNode $fileNode
        }
    }

    if ($rebuildDecisions) {
        Remove-NodesByType -State $state -Types @('decision', 'decision_revision')
        foreach ($refNode in @($state.nodes | Where-Object {
                    $tags = @($_.tags)
                    return ($tags -contains 'decision-ref' -or $tags -contains 'decision-taxonomy')
                })) {
            Remove-NodeById -State $state -NodeId $refNode.id
        }

        Add-DecisionNodes -State $state -DecisionsRoot $DecisionsRoot -ResolvedRoot $ResolvedRoot
    }

    if ($rebuildWorkflow) {
        Remove-NodesByType -State $state -Types @('iteration', 'friction_driver', 'conversation', 'conversation_turn', 'workflow_update', 'workflow_stats', 'change_set', 'test_signal', 'incident', 'ownership_profile', 'trend_snapshot', 'requirement_capture', 'script_execution')
        Add-WorkflowNodes -State $state -MetricsPath $MetricsPath -SummaryPath $SummaryPath
        Add-WorkflowAugmentationNodes -State $state -MetricsPath $MetricsPath -SummaryPath $SummaryPath -ChatLogPath $ChatLogPath -RequirementCapturePath $RequirementCapturePath -PowerShellExecutionHistoryPath $PowerShellExecutionHistoryPath
        Add-WorkflowKnowledgeNodes -State $state -ResolvedRoot $ResolvedRoot -MetricsPath $MetricsPath -SummaryPath $SummaryPath
    }

    Remove-OrphanedCapabilityNodes -State $state

    $tokenIndex = Build-TokenIndex -Nodes $state.nodes
    $pathsOut = Write-RagOutputs -ResolvedOutputDir $ResolvedOutputDir -ResolvedRoot $ResolvedRoot -Nodes $state.nodes -Edges $state.edges -TokenIndex $tokenIndex

    return [PSCustomObject]@{
        mode = 'incremental'
        changed = $paths.Count
        node_count = $state.nodes.Count
        edge_count = $state.edges.Count
        files = @(
            (To-RelativePath -Root $ResolvedRoot -Path $pathsOut.nodesPath),
            (To-RelativePath -Root $ResolvedRoot -Path $pathsOut.edgesPath),
            (To-RelativePath -Root $ResolvedRoot -Path $pathsOut.graphPath),
            (To-RelativePath -Root $ResolvedRoot -Path $pathsOut.tokenIndexPath)
        )
    }
}
