param(
    [string]$ProjectRoot = '.',
    [string]$RagDir = '.mastermind',
    [string]$Query = '',
    [ValidateSet('search', 'decision-timeline', 'decision-taxonomy')]
    [string]$QueryMode = 'search',
    [string]$DecisionId = '',
    [string]$Domain = '',
    [string]$Type = '',
    [int]$Limit = 10,
    [int]$MaxContextNodes = 8,
    [int]$MaxNodeTextChars = 280,
    [int]$ContextCharBudget = 3200,
    [bool]$ExcludeStale = $true,
    [int]$CacheTtlMinutes = 240,
    [int]$CacheMaxEntries = 300,
    [switch]$IncludeNeighbors,
    [switch]$DisableCache,
    [switch]$DisableDeterministicGate,
    [ValidateSet('analysis', 'implementation', 'review', 'other')]
    [string]$WorkflowPhase = 'analysis',
    [switch]$DisableTelemetry,
    [ValidateSet('quiet', 'normal', 'diagnostic')]
    [string]$OutputMode = 'quiet',
    [switch]$Quiet,
    [switch]$Diagnostic,
    [switch]$EmitJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ($Limit -lt 1) { throw 'Limit must be >= 1.' }

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$agentScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $agentScriptDir 'rag/rag-common.ps1')
. (Join-Path $agentScriptDir 'rag/rag-query-core.ps1')
. (Join-Path $agentScriptDir 'rag/rag-query-optimizer.ps1')
. (Join-Path $agentScriptDir 'rag/rag-query-quality.ps1')
. (Join-Path $agentScriptDir 'rag/rag-transparency.ps1')
. (Join-Path $agentScriptDir 'workflow-output.ps1')
. (Join-Path $agentScriptDir 'get-artifact-paths.ps1')

function Normalize-DecisionKey {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return ''
    }

    $normalized = $Value.Trim().ToLowerInvariant()
    $normalized = $normalized -replace '^decision:', ''
    $normalized = $normalized -replace '[^a-z0-9\-_]+', '-'
    $normalized = $normalized -replace '-{2,}', '-'
    return $normalized.Trim('-')
}

$resolvedOutputMode = Resolve-WorkflowOutputMode -OutputMode $OutputMode -Quiet:$Quiet -Diagnostic:$Diagnostic
$VerbosePreference = Enable-DiagnosticOutput -OutputMode $resolvedOutputMode

$resolvedRoot = (Resolve-Path $ProjectRoot).Path
$resolvedRag = if ([System.IO.Path]::IsPathRooted($RagDir)) { $RagDir } else { Join-Path $resolvedRoot $RagDir }
$nodesPath = Join-Path $resolvedRag 'nodes.jsonl'
$edgesPath = Join-Path $resolvedRag 'edges.jsonl'
$tokenIndexPath = Join-Path $resolvedRag 'token-index.json'
$cachePath = Join-Path $resolvedRag 'query-cache.json'
$_paths = Get-ArtifactPaths -ProjectRoot $resolvedRoot
$telemetryPath = $_paths['query_telemetry']
$transparencyTracePath = Join-Path $resolvedRoot '.github/agents/query-transparency.jsonl'
if (-not (Test-Path $nodesPath)) { throw "Missing RAG file: $nodesPath" }

$startedAt = Get-Date
$nodes = Get-Content -Path $nodesPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_ | ConvertFrom-Json }
$nodeById = @{}
foreach ($node in $nodes) { $nodeById[$node.id] = $node }

$edges = @()
if (Test-Path $edgesPath) {
    $edges = Get-Content -Path $edgesPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_ | ConvertFrom-Json }
}
$edgeDegree = Build-EdgeDegreeMap -Edges $edges

$routingProfile = New-QueryRoutingProfile -Query $Query -WorkflowPhase $WorkflowPhase
$effectiveMaxContextNodes = [Math]::Min($MaxContextNodes, [int]$routingProfile.max_context_nodes)
$effectiveContextCharBudget = [Math]::Min($ContextCharBudget, [int]$routingProfile.context_char_budget)
Write-WorkflowDiagnostic -OutputMode $resolvedOutputMode -Message "RAG query routing: query_type=$($routingProfile.query_type), phase=$WorkflowPhase"
Write-WorkflowDiagnostic -OutputMode $resolvedOutputMode -Message "RAG query limits: limit=$Limit, context_nodes=$effectiveMaxContextNodes, context_chars=$effectiveContextCharBudget"

$deterministic = $null
if ($QueryMode -eq 'search' -and -not $DisableDeterministicGate -and [bool]$routingProfile.prefer_deterministic) {
    $deterministic = Get-DeterministicAnswer -Query $Query -Nodes @($nodes) -Domain $Domain
}
$answerMode = if ($QueryMode -eq 'search') {
    if ($null -ne $deterministic) { 'deterministic' } else { 'retrieval' }
}
else {
    'deterministic'
}

$results = @()
if ($QueryMode -ne 'search') {
    $rawDecision = if ([string]::IsNullOrWhiteSpace($DecisionId)) { $Query } else { $DecisionId }
    $normalizedDecision = Normalize-DecisionKey -Value $rawDecision
    if ([string]::IsNullOrWhiteSpace($normalizedDecision)) {
        throw 'DecisionId (or Query) is required for non-search query modes.'
    }

    $decisionNodeId = "decision:$normalizedDecision"
    $decisionNode = if ($nodeById.ContainsKey($decisionNodeId)) { $nodeById[$decisionNodeId] } else { $null }
    if ($null -eq $decisionNode) {
        throw "Decision not found: $decisionNodeId"
    }

    if ($QueryMode -eq 'decision-timeline') {
        $revisionPrefix = "decision_revision:${normalizedDecision}:"
        $revisionCandidates = @($nodes | Where-Object {
                [string]$_.type -eq 'decision_revision' -and [string]$_.id -like "$revisionPrefix*"
            })

        $revisionItems = @($revisionCandidates | ForEach-Object {
                $changedAt = ''
                if ($null -ne $_.metadata -and $null -ne $_.metadata.PSObject.Properties['changed_at']) {
                    $changedAt = [string]$_.metadata.changed_at
                }

                [PSCustomObject]@{
                    sort_changed_at = $changedAt
                    node = $_
                }
            } | Sort-Object @{ Expression = 'sort_changed_at'; Descending = $false }, @{ Expression = { $_.node.id }; Descending = $false })

        $selected = @($revisionItems | Select-Object -Last $Limit)
        $results = @($selected | ForEach-Object {
                [PSCustomObject]@{
                    score = 100
                    freshness = 'unknown'
                    token_hits = 0
                    degree = if ($edgeDegree.ContainsKey([string]$_.node.id)) { $edgeDegree[[string]$_.node.id] } else { 0 }
                    node = $_.node
                }
            })
    }
    else {
        $taxonomyRelations = @('belongs_to_category', 'traces_to_story', 'supports_tech_feature', 'depends_on', 'supersedes', 'alternative_to')
        $taxonomyTargets = New-Object System.Collections.Generic.List[object]
        foreach ($edge in @($edges | Where-Object {
                    [string]$_.from -eq $decisionNodeId -and $taxonomyRelations -contains [string]$_.relation
                })) {
            $targetId = [string]$edge.to
            if ($nodeById.ContainsKey($targetId)) {
                $taxonomyTargets.Add($nodeById[$targetId]) | Out-Null
            }
        }

        $uniqueTaxonomyTargets = @($taxonomyTargets | Group-Object -Property id | ForEach-Object { $_.Group[0] })
        $results = @($uniqueTaxonomyTargets | Select-Object -First $Limit | ForEach-Object {
                [PSCustomObject]@{
                    score = 95
                    freshness = 'unknown'
                    token_hits = 0
                    degree = if ($edgeDegree.ContainsKey([string]$_.id)) { $edgeDegree[[string]$_.id] } else { 0 }
                    node = $_
                }
            })
    }
}
elseif ($answerMode -eq 'deterministic') {
    $results = Get-DeterministicSeedResults -Nodes @($nodes) -Domain $Domain -Limit $Limit
}
else {
    $tokenIndex = @{}
    if (Test-Path $tokenIndexPath) {
        $tokenIndexObj = Get-Content -Path $tokenIndexPath -Raw | ConvertFrom-Json
        foreach ($property in $tokenIndexObj.PSObject.Properties) { $tokenIndex[$property.Name] = @($property.Value) }
    }

    $candidateIds = New-Object System.Collections.Generic.HashSet[string]
    $tokenHitsMap = @{}
    if (-not [string]::IsNullOrWhiteSpace($Query)) {
        $tokens = [regex]::Matches($Query.ToLowerInvariant(), '[a-z0-9_\-]{2,}') | ForEach-Object { $_.Value }
        foreach ($token in $tokens) {
            if (-not $tokenIndex.ContainsKey($token)) { continue }
            foreach ($nodeId in $tokenIndex[$token]) {
                [void]$candidateIds.Add([string]$nodeId)
                if (-not $tokenHitsMap.ContainsKey($nodeId)) { $tokenHitsMap[$nodeId] = 0 }
                $tokenHitsMap[$nodeId] += 1
            }
        }
    }
    else {
        foreach ($node in $nodes) { [void]$candidateIds.Add([string]$node.id) }
    }

    $filtered = New-Object System.Collections.Generic.List[object]
    foreach ($candidateId in $candidateIds) {
        if (-not $nodeById.ContainsKey($candidateId)) { continue }
        $node = $nodeById[$candidateId]
        if (-not [string]::IsNullOrWhiteSpace($Domain) -and $node.domain -ne $Domain) { continue }
        if (-not [string]::IsNullOrWhiteSpace($Type) -and $node.type -ne $Type) { continue }
        $tokenHits = if ($tokenHitsMap.ContainsKey($candidateId)) { $tokenHitsMap[$candidateId] } else { 0 }
        $degree = if ($edgeDegree.ContainsKey($candidateId)) { $edgeDegree[$candidateId] } else { 0 }
        $scored = New-ScoredResult -ResolvedRoot $resolvedRoot -Node $node -TokenHits $tokenHits -Degree $degree -ExcludeStale $ExcludeStale
        if ($null -ne $scored) { $filtered.Add($scored) }
    }

    $results = $filtered | Sort-Object @{ Expression = 'score'; Descending = $true }, @{ Expression = { $_.node.title }; Descending = $false } | Select-Object -First $Limit
}

$resultNodes = @($results | ForEach-Object { $_.node })
$results = Optimize-RankedResults -Results @($results) -RoutingProfile $routingProfile -Limit $Limit
$contextWindow = New-ContextWindow -Results @($results) -MaxNodes $effectiveMaxContextNodes -MaxNodeTextChars $MaxNodeTextChars -CharBudget $effectiveContextCharBudget
$contextNodeIds = @($contextWindow.nodes | ForEach-Object { [string]$_.id })
$graphStamp = Get-GraphVersionStamp -NodesPath $nodesPath -EdgesPath $edgesPath
$signatureSeed = "$QueryMode|$DecisionId|$Query|$Domain|$Type|$Limit|$ExcludeStale|$answerMode|$($contextNodeIds -join ';')|$graphStamp|$effectiveMaxContextNodes|$MaxNodeTextChars|$effectiveContextCharBudget|$WorkflowPhase"
$signature = Get-Sha256Hex -Text $signatureSeed

$cacheHit = $false
$output = $null
if (-not $DisableCache) {
    $cached = Get-CachedQueryOutput -CachePath $cachePath -Signature $signature -TtlMinutes $CacheTtlMinutes
    if ($null -ne $cached) { $cacheHit = $true; $output = $cached }
}
Write-WorkflowDiagnostic -OutputMode $resolvedOutputMode -Message "RAG query execution: answer_mode=$answerMode, cache_hit=$cacheHit"

if ($null -eq $output) {
    $neighborEdges = @(); $neighborNodes = @()
    if ($IncludeNeighbors -and $resultNodes.Count -gt 0) {
        $seedIds = New-Object System.Collections.Generic.HashSet[string]
        foreach ($node in $resultNodes) { [void]$seedIds.Add([string]$node.id) }
        foreach ($edge in $edges) {
            if ($seedIds.Contains([string]$edge.from) -or $seedIds.Contains([string]$edge.to)) {
                $neighborEdges += $edge
                if ($nodeById.ContainsKey([string]$edge.from)) { $neighborNodes += $nodeById[[string]$edge.from] }
                if ($nodeById.ContainsKey([string]$edge.to)) { $neighborNodes += $nodeById[[string]$edge.to] }
            }
        }
        $neighborNodes = $neighborNodes | Group-Object -Property id | ForEach-Object { $_.Group[0] }
    }

    $output = [PSCustomObject]@{
        query = $Query; query_mode = $QueryMode; decision_id = $DecisionId; domain = $Domain; type = $Type; limit = $Limit; exclude_stale = $ExcludeStale
        answer_mode = $answerMode
        deterministic_answer = if ($null -ne $deterministic) { [string]$deterministic.text } else { '' }
        context_window = $contextWindow
        result_count = $resultNodes.Count
        results = $results
        neighbors = [PSCustomObject]@{ node_count = @($neighborNodes).Count; edge_count = @($neighborEdges).Count; nodes = $neighborNodes; edges = $neighborEdges }
        cache = [PSCustomObject]@{ hit = $false; signature = $signature; ttl_minutes = $CacheTtlMinutes }
    }
    if (-not $DisableCache) { Save-QueryOutputToCache -CachePath $cachePath -Signature $signature -Output $output -MaxEntries $CacheMaxEntries }
}

$output.cache = [PSCustomObject]@{ hit = $cacheHit; signature = $signature; ttl_minutes = $CacheTtlMinutes }
Write-WorkflowDiagnostic -OutputMode $resolvedOutputMode -Message "RAG query completed: result_count=$($output.result_count)"

$latencyMs = [int][Math]::Round(((Get-Date) - $startedAt).TotalMilliseconds, 0)
$queryHash = Get-Sha256Hex -Text $Query
$contextText = ($contextWindow.capsules -join ' ') + ' ' + ($contextWindow.nodes | ForEach-Object { [string]$_.text } | Out-String)
$outputText = if ($output.deterministic_answer) { [string]$output.deterministic_answer } else { (($output.results | ForEach-Object { [string]$_.node.title }) -join ' ') }
$contextLines = Get-LineCount -Text $contextText
$outputLines = Get-LineCount -Text $outputText
$usefulnessScore = Get-RagUsefulnessScore -Results @($results) -Limit $Limit -ContextChars ([int]$contextWindow.total_chars) -ContextCharBudget $effectiveContextCharBudget -CacheHit $cacheHit -AnswerMode [string]$output.answer_mode
$quality = New-QueryQualityMetrics -Query $Query -Results @($results) -ContextChars ([int]$contextWindow.total_chars) -OutputChars $outputText.Length
$answerContract = New-AnswerContract -Output $output -Quality $quality -RoutingProfile $routingProfile
$contextBrief = New-ContextBriefV1 -Query $Query -RoutingProfile $routingProfile -Results @($results) -Limit $Limit
$contractTransparency = New-TransparencyContractV1 -Query $Query -WorkflowPhase $WorkflowPhase -Output $output -Results @($results) -Quality $quality -AnswerContract $answerContract -QueryHash $queryHash
$output | Add-Member -NotePropertyName utility -NotePropertyValue ([PSCustomObject]@{ usefulness_score = $usefulnessScore }) -Force
$output | Add-Member -NotePropertyName quality -NotePropertyValue $quality -Force
$output | Add-Member -NotePropertyName answer_contract -NotePropertyValue $answerContract -Force
$output | Add-Member -NotePropertyName context_brief_v1 -NotePropertyValue $contextBrief -Force
$output | Add-Member -NotePropertyName contract_transparency_v1 -NotePropertyValue $contractTransparency -Force
if (-not $DisableTelemetry) {
    Write-QueryTelemetry -Path $telemetryPath -Data @{
        date = (Get-Date).ToString('s'); query_hash = $queryHash; answer_mode = [string]$output.answer_mode
        workflow_phase = $WorkflowPhase
        cache_hit = if ($cacheHit) { '1' } else { '0' }; result_count = [int]$output.result_count; context_chars = [int]$contextWindow.total_chars
        context_lines = $contextLines; output_chars_generated = $outputText.Length; output_lines_generated = $outputLines
        input_tokens_est = (Get-ApproxTokenCount -Text $contextText); output_tokens_est = (Get-ApproxTokenCount -Text $outputText)
        latency_ms = $latencyMs; usefulness_score = $usefulnessScore; query_type = [string]$quality.query_type
        actionable_hit = [int]$quality.actionable_hit; freshness_hit_rate = [double]$quality.freshness_hit_rate
        decision_grounding_rate = [double]$quality.decision_grounding_rate; context_waste_ratio = [double]$quality.context_waste_ratio
        top_node_ids = ($contextNodeIds -join '|')
        transparency_verdict = [string]$contractTransparency.fit_assessment.verdict
        transparency_rejected = if ([bool]$contractTransparency.final_decision.rejected) { '1' } else { '0' }
    }
    Write-TransparencyTrace -Path $transparencyTracePath -Contract $contractTransparency
}

if ($EmitJson) {
    $output | ConvertTo-Json -Depth 8
}
else {
    Write-WorkflowInfo -Message "RAG query results: $($output.result_count)" -OutputMode $resolvedOutputMode -EmitJson:$EmitJson
    Write-WorkflowInfo -Message "Answer mode: $($output.answer_mode)" -OutputMode $resolvedOutputMode -EmitJson:$EmitJson
    Write-WorkflowInfo -Message "Usefulness score: $($output.utility.usefulness_score) | query_type=$($output.quality.query_type) | actionable=$($output.quality.actionable_hit)" -OutputMode $resolvedOutputMode -EmitJson:$EmitJson
    Write-WorkflowInfo -Message "Context window: nodes=$($output.context_window.node_count), chars=$($output.context_window.total_chars) | cache_hit=$cacheHit" -OutputMode $resolvedOutputMode -EmitJson:$EmitJson
    Write-WorkflowDiagnostic -Message "Query quality: freshness_hit_rate=$($output.quality.freshness_hit_rate)% | decision_grounding_rate=$($output.quality.decision_grounding_rate)% | context_waste_ratio=$($output.quality.context_waste_ratio)%" -OutputMode $resolvedOutputMode
    Write-WorkflowDiagnostic -Message "Contract: intents=$($output.answer_contract.intents -join '|') | blockers=$($output.answer_contract.blockers -join '|') | next_step=$($output.answer_contract.next_step)" -OutputMode $resolvedOutputMode
    Write-WorkflowDiagnostic -Message "Context brief: mode=$($output.context_brief_v1.mode) | query_type=$($output.context_brief_v1.query_type) | top_files=$($output.context_brief_v1.top_files -join '|') | risks=$($output.context_brief_v1.risks -join '|') | tests=$($output.context_brief_v1.recommended_tests -join '|')" -OutputMode $resolvedOutputMode
    Write-WorkflowDiagnostic -Message "Transparency: query=$($output.contract_transparency_v1.user_question) | verdict=$($output.contract_transparency_v1.fit_assessment.verdict) | rejected=$($output.contract_transparency_v1.final_decision.rejected)" -OutputMode $resolvedOutputMode
    if (@($output.contract_transparency_v1.fit_assessment.reasons).Count -gt 0) {
        Write-WorkflowDiagnostic -Message "Reject reasons: $($output.contract_transparency_v1.fit_assessment.reasons -join '|')" -OutputMode $resolvedOutputMode
    }
    foreach ($rawItem in @($output.contract_transparency_v1.raw_results | Select-Object -First 3)) {
        Write-WorkflowDiagnostic -Message "raw: id=$($rawItem.id) | score=$($rawItem.score) | type=$($rawItem.type) | title=$($rawItem.title)" -OutputMode $resolvedOutputMode
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$output.deterministic_answer)) { Write-WorkflowDiagnostic -Message "Deterministic: $($output.deterministic_answer)" -OutputMode $resolvedOutputMode }
    Write-WorkflowDiagnostic -Message "Generated output: chars=$($outputText.Length), lines=$outputLines" -OutputMode $resolvedOutputMode
    foreach ($capsule in @($output.context_window.capsules)) { Write-WorkflowDiagnostic -Message "- capsule: $capsule" -OutputMode $resolvedOutputMode }
    foreach ($item in $results) {
        $domainText = if ([string]::IsNullOrWhiteSpace($item.node.domain)) { 'na' } else { [string]$item.node.domain }
        Write-WorkflowDiagnostic -Message "- score=$($item.score) | freshness=$($item.freshness) | type=$($item.node.type) | domain=$domainText | id=$($item.node.id)" -OutputMode $resolvedOutputMode
    }
    if ($IncludeNeighbors) { Write-WorkflowDiagnostic -Message "Neighbors: nodes=$($output.neighbors.node_count), edges=$($output.neighbors.edge_count)" -OutputMode $resolvedOutputMode }
}
