param(
    [string]$ProjectRoot = '.',
    [string]$OutputDir = '.mastermind',
    [int]$MaxCodeFiles = 4000,
    [switch]$Incremental,
    [string[]]$ChangedPaths = @(),
    [switch]$AllowAutomaticFullRebuild,
    [switch]$SkipCodeIndex,
    [ValidateSet('none', 'index', 'summaries', 'index-and-summaries')]
    [string]$PartialRebuildScope = 'none',
    [ValidateSet('quiet', 'normal', 'diagnostic')]
    [string]$OutputMode = 'quiet',
    [switch]$Quiet,
    [switch]$Diagnostic,
    [switch]$EmitJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$agentScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $agentScriptDir 'rag/rag-common.ps1')
. (Join-Path $agentScriptDir 'rag/rag-graph.ps1')
. (Join-Path $agentScriptDir 'rag/rag-ingest-workflow.ps1')
. (Join-Path $agentScriptDir 'rag/rag-ingest-conversations.ps1')
. (Join-Path $agentScriptDir 'rag/workflow-knowledge/workflow-knowledge-core.ps1')
. (Join-Path $agentScriptDir 'rag/workflow-knowledge/workflow-knowledge-nodes.ps1')
. (Join-Path $agentScriptDir 'rag/rag-ingest-artifacts.ps1')
. (Join-Path $agentScriptDir 'rag/rag-dependencies.ps1')
. (Join-Path $agentScriptDir 'rag/rag-semantic.ps1')
. (Join-Path $agentScriptDir 'rag/rag-output.ps1')
. (Join-Path $agentScriptDir 'rag/rag-incremental.ps1')
. (Join-Path $agentScriptDir 'workflow-output.ps1')
. (Join-Path $agentScriptDir 'mastermind-paths.ps1')
. (Join-Path $agentScriptDir 'get-artifact-paths.ps1')

$resolvedOutputMode = Resolve-WorkflowOutputMode -OutputMode $OutputMode -Quiet:$Quiet -Diagnostic:$Diagnostic
$VerbosePreference = Enable-DiagnosticOutput -OutputMode $resolvedOutputMode

$resolvedRoot = (Resolve-Path $ProjectRoot).Path
$resolvedOutputDir = Resolve-AbsolutePath -BaseRoot $resolvedRoot -Path $OutputDir
Ensure-Directory $resolvedOutputDir

Write-WorkflowDiagnostic -OutputMode $resolvedOutputMode -Message "RAG build start: incremental=$Incremental, partial_scope=$PartialRebuildScope, skip_code_index=$SkipCodeIndex"

$_paths = Get-ArtifactPaths -ProjectRoot $resolvedRoot
$metricsPath = $_paths['workflow_metrics_log']
$summaryPath = $_paths['workflow_summary_log']
$chatLogPath = $_paths['workflow_chat_log']
$requirementCapturePath = $_paths['requirement_capture_log']
$powerShellExecutionHistoryPath = $_paths['powershell_execution_history']
$customizationRoots = Get-MastermindCustomizationRoots -ResolvedRoot $resolvedRoot
$skillsRoots = @($customizationRoots.skill_roots)
$agentsRoots = @($customizationRoots.agent_roots)
$decisionsRoot = Join-Path $resolvedRoot '.mastermind/decisions'
$fullBuildMarkerPath = Join-Path $resolvedOutputDir 'full-build.marker'

if ($Incremental -and -not $SkipCodeIndex) {
    Write-WorkflowDiagnostic -OutputMode $resolvedOutputMode -Message "RAG build incremental mode: changed_paths=$(@($ChangedPaths).Count)"

    if (-not (Test-Path $fullBuildMarkerPath)) {
        $firstBuildMessage = 'Incremental build requires a prior full build. Run once manually: .github/agents/build-rag-graph.ps1 -ProjectRoot . -OutputDir .mastermind -AllowAutomaticFullRebuild'
        Write-WorkflowDiagnostic -OutputMode $resolvedOutputMode -Message 'RAG build fallback reason: first-build-requires-full'
        if ($EmitJson) {
            [PSCustomObject]@{
                mode = 'fallback-full-required'
                reason = 'first-build-requires-full'
                recommendation = $firstBuildMessage
            } | ConvertTo-Json -Depth 6
            return
        }

        throw $firstBuildMessage
    }

    $incrementalResult = Invoke-IncrementalRagBuild -ResolvedRoot $resolvedRoot -ResolvedOutputDir $resolvedOutputDir -SkillsRoots $skillsRoots -AgentsRoots $agentsRoots -DecisionsRoot $decisionsRoot -MetricsPath $metricsPath -SummaryPath $summaryPath -ChatLogPath $chatLogPath -RequirementCapturePath $requirementCapturePath -PowerShellExecutionHistoryPath $powerShellExecutionHistoryPath -ChangedPaths $ChangedPaths
    if ($incrementalResult.mode -eq 'incremental' -or $incrementalResult.mode -eq 'noop') {
        if ($EmitJson) {
            $incrementalResult | ConvertTo-Json -Depth 6
        }
        else {
            if ($incrementalResult.mode -eq 'noop') {
                Write-WorkflowInfo -Message 'RAG incremental: no changes detected, graph unchanged.' -OutputMode $resolvedOutputMode -EmitJson:$EmitJson
            }
            else {
                Write-WorkflowInfo -Message "RAG graph incrementally updated: changed=$($incrementalResult.changed), nodes=$($incrementalResult.node_count), edges=$($incrementalResult.edge_count)" -OutputMode $resolvedOutputMode -EmitJson:$EmitJson
                Write-WorkflowInfo -Message "Output: $($resolvedOutputDir.Replace('\\', '/'))" -OutputMode $resolvedOutputMode -EmitJson:$EmitJson
            }
        }

        return
    }

    if ($incrementalResult.mode -eq 'fallback-full' -and -not $AllowAutomaticFullRebuild) {
        $message = "Incremental build cannot proceed: $($incrementalResult.reason). Run manual full rebuild only if needed: .github/agents/build-rag-graph.ps1 -ProjectRoot . -OutputDir .mastermind -AllowAutomaticFullRebuild"
        Write-WorkflowDiagnostic -OutputMode $resolvedOutputMode -Message "RAG build fallback reason: $($incrementalResult.reason)"
        if ($EmitJson) {
            [PSCustomObject]@{
                mode = 'fallback-full-required'
                reason = $incrementalResult.reason
                recommendation = $message
            } | ConvertTo-Json -Depth 6
            return
        }

        throw $message
    }
}

if ($PartialRebuildScope -ne 'none') {
    if ($Incremental) {
        throw 'PartialRebuildScope cannot be combined with -Incremental.'
    }

    if ($SkipCodeIndex -and ($PartialRebuildScope -eq 'index' -or $PartialRebuildScope -eq 'index-and-summaries')) {
        throw 'PartialRebuildScope=index or index-and-summaries cannot be combined with -SkipCodeIndex.'
    }

    $selectiveResult = Invoke-SelectiveRagRebuild -ResolvedRoot $resolvedRoot -ResolvedOutputDir $resolvedOutputDir -MaxCodeFiles $MaxCodeFiles -Scope $PartialRebuildScope
    if ($selectiveResult.mode -eq 'fallback-full') {
        $message = "Selective rebuild cannot proceed: $($selectiveResult.reason). Run full build first: .github/agents/build-rag-graph.ps1 -ProjectRoot . -OutputDir .mastermind"
        if ($EmitJson) {
            [PSCustomObject]@{
                mode = 'fallback-full-required'
                reason = $selectiveResult.reason
                recommendation = $message
                scope = $PartialRebuildScope
            } | ConvertTo-Json -Depth 6
            return
        }

        throw $message
    }

    if ($EmitJson) {
        $selectiveResult | ConvertTo-Json -Depth 6
    }
    else {
        Write-WorkflowInfo -Message "RAG selective rebuild completed: scope=$($selectiveResult.scope), nodes=$($selectiveResult.node_count), edges=$($selectiveResult.edge_count)" -OutputMode $resolvedOutputMode -EmitJson:$EmitJson
        Write-WorkflowInfo -Message "Output: $($resolvedOutputDir.Replace('\\', '/'))" -OutputMode $resolvedOutputMode -EmitJson:$EmitJson
    }

    return
}

$state = New-RagState
Add-GuardNodes -State $state
Add-SkillNodes -State $state -SkillsRoots $skillsRoots -ResolvedRoot $resolvedRoot
Add-AgentNodes -State $state -AgentsRoots $agentsRoots -ResolvedRoot $resolvedRoot
Add-WorkflowNodes -State $state -MetricsPath $metricsPath -SummaryPath $summaryPath
Add-WorkflowAugmentationNodes -State $state -MetricsPath $metricsPath -SummaryPath $summaryPath -ChatLogPath $chatLogPath -RequirementCapturePath $requirementCapturePath -PowerShellExecutionHistoryPath $powerShellExecutionHistoryPath
Add-WorkflowKnowledgeNodes -State $state -ResolvedRoot $resolvedRoot -MetricsPath $metricsPath -SummaryPath $summaryPath
Add-FeatureNodes -State $state -ResolvedRoot $resolvedRoot

if (-not $SkipCodeIndex) {
    Add-CodeNodes -State $state -ResolvedRoot $resolvedRoot -MaxCodeFiles $MaxCodeFiles
    Add-CodeDependencyEdges -State $state -ResolvedRoot $resolvedRoot
}

Add-DecisionNodes -State $state -DecisionsRoot $decisionsRoot -ResolvedRoot $resolvedRoot
Connect-WorkflowCrossLinks -State $state
Add-SemanticNodes -State $state -ResolvedRoot $resolvedRoot

$tokenIndex = Build-TokenIndex -Nodes $state.nodes
$paths = Write-RagOutputs -ResolvedOutputDir $resolvedOutputDir -ResolvedRoot $resolvedRoot -Nodes $state.nodes -Edges $state.edges -TokenIndex $tokenIndex
Set-Content -Path $fullBuildMarkerPath -Value ((Get-Date).ToString('s')) -Encoding UTF8
$result = New-BuildResult -ResolvedOutputDir $resolvedOutputDir -ResolvedRoot $resolvedRoot -NodeCount $state.nodes.Count -EdgeCount $state.edges.Count -Paths $paths
Write-WorkflowDiagnostic -OutputMode $resolvedOutputMode -Message "RAG build completed: nodes=$($state.nodes.Count), edges=$($state.edges.Count)"

if ($EmitJson) {
    $result | ConvertTo-Json -Depth 6
}
else {
    Write-WorkflowInfo -Message "RAG graph generated: nodes=$($state.nodes.Count), edges=$($state.edges.Count)" -OutputMode $resolvedOutputMode -EmitJson:$EmitJson
    Write-WorkflowInfo -Message "Output: $($resolvedOutputDir.Replace('\\', '/'))" -OutputMode $resolvedOutputMode -EmitJson:$EmitJson
}
