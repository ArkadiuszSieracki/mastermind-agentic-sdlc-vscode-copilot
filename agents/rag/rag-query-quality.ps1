Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-QueryType {
    param([string]$Query)

    $q = if ([string]::IsNullOrWhiteSpace($Query)) { '' } else { $Query.ToLowerInvariant() }
    if ($q -match 'status|metryk|metrics|wfi|vpr|pfr|srr|trend|incydent|incident') { return 'status' }
    if ($q -match 'test|bdd|cucumber|reqnroll|coverage|preflight') { return 'test' }
    if ($q -match 'architekt|architecture|decision|domain|ddd|solid') { return 'architecture' }
    if ($q -match "bug|error|exception|stack|fail|doesn.?t|nie dziala") { return 'debug' }
    if ($q -match 'feature|flow|wizard|component') { return 'feature' }
    return 'general'
}

function Get-ActionableHit {
    param([object[]]$Results)

    $actionableTypes = @('decision', 'business_capability', 'workflow_update', 'workflow_stats', 'trend_snapshot', 'incident', 'change_set', 'feature_summary', 'file_summary')
    $hasActionable = @($Results | Where-Object { $actionableTypes -contains [string]$_.node.type }).Count -gt 0
    return $(if ($hasActionable) { 1 } else { 0 })
}

function Get-FreshnessHitRate {
    param([object[]]$Results)

    $total = @($Results).Count
    if ($total -le 0) { return 0.0 }
    $fresh = @($Results | Where-Object { [string]$_.freshness -eq 'fresh' }).Count
    return [Math]::Round(($fresh / [double]$total) * 100.0, 2)
}

function Get-DecisionGroundingRate {
    param([object[]]$Results)

    $total = @($Results).Count
    if ($total -le 0) { return 0.0 }

    $groundingTypes = @('decision', 'business_capability', 'feature_summary', 'feature')
    $grounded = @($Results | Where-Object { $groundingTypes -contains [string]$_.node.type }).Count
    return [Math]::Round(($grounded / [double]$total) * 100.0, 2)
}

function Get-ContextWasteRatio {
    param(
        [int]$ContextChars,
        [int]$OutputChars
    )

    if ($ContextChars -le 0) { return 0.0 }
    $ratio = 1.0 - [Math]::Min(($OutputChars / [double]$ContextChars), 1.0)
    return [Math]::Round($ratio * 100.0, 2)
}

function New-QueryQualityMetrics {
    param(
        [string]$Query,
        [object[]]$Results,
        [int]$ContextChars,
        [int]$OutputChars
    )

    return [PSCustomObject]@{
        query_type = Get-QueryType -Query $Query
        actionable_hit = Get-ActionableHit -Results $Results
        freshness_hit_rate = Get-FreshnessHitRate -Results $Results
        decision_grounding_rate = Get-DecisionGroundingRate -Results $Results
        context_waste_ratio = Get-ContextWasteRatio -ContextChars $ContextChars -OutputChars $OutputChars
    }
}

function New-QueryRoutingProfile {
    param(
        [string]$Query,
        [string]$WorkflowPhase
    )

    $queryType = Get-QueryType -Query $Query
    $queryText = if ([string]::IsNullOrWhiteSpace($Query)) { '' } else { $Query.ToLowerInvariant() }
    $mode = 'code-first'
    if ($queryText -match 'status|trend|telemetry|report|audit') {
        $mode = 'audit'
    }

    $codeFirstHardCap = if ($mode -eq 'code-first') { 0.8 } else { 0.0 }
    $preferDeterministic = $false
    $preferredAnswerMode = 'retrieval'
    $maxContextNodes = 8
    $contextCharBudget = 3200
    $requiredTypes = @()
    $priorityTypes = @()

    switch ($queryType) {
        'status' {
            $preferDeterministic = $true
            $preferredAnswerMode = 'deterministic'
            $maxContextNodes = 5
            $contextCharBudget = 1800
            # Status queries should work with workflow telemetry even when decision/trend nodes are sparse.
            $requiredTypes = @('workflow_stats')
            $priorityTypes = @('workflow_stats', 'trend_snapshot', 'ownership_profile', 'decision')
        }
        'architecture' {
            $preferDeterministic = $false
            $preferredAnswerMode = 'retrieval'
            $maxContextNodes = 7
            $contextCharBudget = 2800
            $requiredTypes = @('decision')
            $priorityTypes = @('decision', 'business_capability', 'feature_summary', 'file_summary')
        }
        'debug' {
            $preferDeterministic = $false
            $preferredAnswerMode = 'retrieval'
            $maxContextNodes = 8
            $contextCharBudget = 3000
            $requiredTypes = @('incident')
            $priorityTypes = @('incident', 'change_set', 'test_signal', 'workflow_update', 'decision')
        }
        default {
            $requiredTypes = @()
            $priorityTypes = @('decision', 'feature_summary', 'file_summary')
        }
    }

    if ($WorkflowPhase -eq 'review') {
        $requiredTypes = @($requiredTypes + @('decision') | Select-Object -Unique)
        $priorityTypes = @($priorityTypes + @('decision', 'workflow_stats') | Select-Object -Unique)
        if ($queryType -eq 'status') {
            $maxContextNodes = [Math]::Min($maxContextNodes, 4)
            $contextCharBudget = [Math]::Min($contextCharBudget, 1600)
        }
    }

    if ($WorkflowPhase -eq 'analysis' -and $queryType -eq 'status') {
        $priorityTypes = @('workflow_stats', 'trend_snapshot', 'ownership_profile', 'decision')
    }

    return [PSCustomObject]@{
        mode = $mode
        query_type = $queryType
        prefer_deterministic = $preferDeterministic
        preferred_answer_mode = $preferredAnswerMode
        max_context_nodes = $maxContextNodes
        context_char_budget = $contextCharBudget
        code_first_hard_cap = $codeFirstHardCap
        required_types = @($requiredTypes)
        priority_types = @($priorityTypes)
    }
}

function Test-IsCodeFirstType {
    param([string]$NodeType)

    $codeFirstTypes = @('code_file', 'file_summary', 'feature', 'feature_summary')
    return $codeFirstTypes -contains [string]$NodeType
}

function Test-IsGeneratedArtifactNode {
    param([object]$Node)

    $nodeType = [string]$Node.type
    $generatedTypes = @('workflow_stats', 'workflow_update', 'change_set', 'conversation')
    if ($generatedTypes -contains $nodeType) { return $true }

    $path = [string]$Node.path
    $id = [string]$Node.id
    $title = [string]$Node.title
    $text = [string]$Node.text
    $compound = "$path|$id|$title|$text".ToLowerInvariant().Replace('\\', '/')

    $generatedPathPatterns = @(
        'docs/wiki-pack/',
        'docs/en/',
        'docs/pl/',
        '.github/agents/rag/graph.json',
        '.github/agents/rag/nodes.jsonl',
        '.github/agents/rag/edges.jsonl',
        '.github/agents/rag/token-index.json',
        '.github/agents/rag/full-build.marker',
        '.mastermind/workflow-summary-log.csv',
        '.mastermind/workflow-metrics-log.csv'
    )

    foreach ($pattern in $generatedPathPatterns) {
        if ($compound.Contains($pattern)) { return $true }
    }

    return $false
}

function Get-IntentAwareBoost {
    param(
        [object]$Node,
        [string]$QueryType
    )

    $nodeType = [string]$Node.type
    $path = ([string]$Node.path).ToLowerInvariant().Replace('\\', '/')
    $title = ([string]$Node.title).ToLowerInvariant()
    $text = ([string]$Node.text).ToLowerInvariant()
    $corpus = "$path|$title|$text"
    $boost = 0

    switch ($QueryType) {
        'architecture' {
            if ($nodeType -eq 'decision') { $boost += 6 }
            if ($nodeType -eq 'business_capability') { $boost += 4 }
            if ($corpus -match 'architect|domain|ddd|adr|solid') { $boost += 3 }
            if ($path -match 'architect|domain|adr|decision') { $boost += 3 }
        }
        'debug' {
            if ($nodeType -eq 'incident') { $boost += 6 }
            if ($nodeType -eq 'change_set' -or $nodeType -eq 'workflow_update') { $boost += 4 }
            if ($corpus -match 'error|exception|fail|stack|incident') { $boost += 3 }
        }
        'test' {
            if ($nodeType -eq 'test_signal') { $boost += 6 }
            if ($corpus -match 'test|bdd|cucumber|reqnroll|coverage') { $boost += 4 }
        }
        'feature' {
            if ($nodeType -eq 'feature' -or $nodeType -eq 'feature_summary') { $boost += 5 }
            if ($nodeType -eq 'code_file' -or $nodeType -eq 'file_summary') { $boost += 2 }
            if ($corpus -match 'feature|wizard|flow|component') { $boost += 3 }
        }
        'status' {
            if ($nodeType -eq 'workflow_stats' -or $nodeType -eq 'trend_snapshot') { $boost += 6 }
            if ($corpus -match 'status|trend|metric|telemetry|wfi|vpr|pfr|srr') { $boost += 4 }
        }
        default {
            if ($nodeType -eq 'decision') { $boost += 1 }
        }
    }

    return $boost
}

function Optimize-RankedResults {
    param(
        [object[]]$Results,
        [object]$RoutingProfile,
        [int]$Limit
    )

    $priorityMap = @{}
    for ($i = 0; $i -lt $RoutingProfile.priority_types.Count; $i++) {
        $priorityMap[[string]$RoutingProfile.priority_types[$i]] = ($RoutingProfile.priority_types.Count - $i)
    }

    $boosted = @($Results | ForEach-Object {
            $nodeType = [string]$_.node.type
            $priorityBoost = 0
            if ($priorityMap.ContainsKey($nodeType)) {
                $priorityBoost = [int]$priorityMap[$nodeType] * 3
            }
            $intentBoost = Get-IntentAwareBoost -Node $_.node -QueryType ([string]$RoutingProfile.query_type)
            $isCodeFirstType = Test-IsCodeFirstType -NodeType $nodeType
            $isGeneratedArtifact = Test-IsGeneratedArtifactNode -Node $_.node

            [PSCustomObject]@{
                score = [int]$_.score + $priorityBoost + $intentBoost
                freshness = [string]$_.freshness
                token_hits = [int]$_.token_hits
                degree = [int]$_.degree
                is_code_first_type = $isCodeFirstType
                is_generated_artifact = $isGeneratedArtifact
                node = $_.node
            }
        })

    $sorted = @($boosted | Sort-Object @{ Expression = 'score'; Descending = $true }, @{ Expression = { $_.node.title }; Descending = $false })
    if ([string]$RoutingProfile.mode -eq 'code-first') {
        $sorted = @($sorted | Where-Object { -not [bool]$_.is_generated_artifact })
    }

    $requiredTypes = @($RoutingProfile.required_types)
    if ($requiredTypes.Count -eq 0) {
        $requiredlessPicked = New-Object System.Collections.Generic.List[object]
        $requiredlessPickedIds = New-Object System.Collections.Generic.HashSet[string]

        $hardCap = [double]$RoutingProfile.code_first_hard_cap
        if ([string]$RoutingProfile.mode -eq 'code-first' -and $hardCap -gt 0.0) {
            $targetCodeFirst = [Math]::Ceiling($Limit * $hardCap)
            $availableCodeFirst = @($sorted | Where-Object { [bool]$_.is_code_first_type }).Count
            $mustTakeCodeFirst = [Math]::Min([int]$targetCodeFirst, [int]$availableCodeFirst)

            foreach ($candidate in $sorted) {
                if ($requiredlessPicked.Count -ge $mustTakeCodeFirst) { break }
                if (-not [bool]$candidate.is_code_first_type) { continue }
                if ($requiredlessPickedIds.Contains([string]$candidate.node.id)) { continue }
                $requiredlessPicked.Add($candidate)
                [void]$requiredlessPickedIds.Add([string]$candidate.node.id)
            }
        }

        foreach ($candidate in $sorted) {
            if ($requiredlessPicked.Count -ge $Limit) { break }
            if ($requiredlessPickedIds.Contains([string]$candidate.node.id)) { continue }
            $requiredlessPicked.Add($candidate)
            [void]$requiredlessPickedIds.Add([string]$candidate.node.id)
        }

        return @($requiredlessPicked.ToArray())
    }

    $requiredCandidates = @($sorted | Where-Object { $requiredTypes -contains [string]$_.node.type })
    if ($requiredCandidates.Count -eq 0) {
        return @($sorted | Select-Object -First $Limit)
    }

    $picked = New-Object System.Collections.Generic.List[object]
    $pickedIds = New-Object System.Collections.Generic.HashSet[string]

    foreach ($candidate in $requiredCandidates) {
        if ($picked.Count -ge $Limit) { break }
        if ($pickedIds.Contains([string]$candidate.node.id)) { continue }
        $picked.Add($candidate)
        [void]$pickedIds.Add([string]$candidate.node.id)
    }

    $hardCap = [double]$RoutingProfile.code_first_hard_cap
    if ([string]$RoutingProfile.mode -eq 'code-first' -and $hardCap -gt 0.0) {
        $targetCodeFirst = [Math]::Ceiling($Limit * $hardCap)
        $availableCodeFirst = @($sorted | Where-Object { [bool]$_.is_code_first_type }).Count
        $mustTakeCodeFirst = [Math]::Min([int]$targetCodeFirst, [int]$availableCodeFirst)
        $pickedCodeFirst = @($picked.ToArray() | Where-Object { [bool]$_.is_code_first_type }).Count

        foreach ($candidate in $sorted) {
            if ($picked.Count -ge $Limit) { break }
            if ($pickedCodeFirst -ge $mustTakeCodeFirst) { break }
            if ($pickedIds.Contains([string]$candidate.node.id)) { continue }
            if (-not [bool]$candidate.is_code_first_type) { continue }
            $picked.Add($candidate)
            [void]$pickedIds.Add([string]$candidate.node.id)
            $pickedCodeFirst += 1
        }
    }

    foreach ($candidate in $sorted) {
        if ($picked.Count -ge $Limit) { break }
        if ($pickedIds.Contains([string]$candidate.node.id)) { continue }
        $picked.Add($candidate)
        [void]$pickedIds.Add([string]$candidate.node.id)
    }

    return @($picked.ToArray())
}

function New-ContextBriefV1 {
    param(
        [string]$Query,
        [object]$RoutingProfile,
        [object[]]$Results,
        [int]$Limit
    )

    $fileSet = New-Object System.Collections.Generic.HashSet[string]
    foreach ($result in @($Results)) {
        $node = $result.node
        $path = [string]$node.path
        if ([string]::IsNullOrWhiteSpace($path)) {
            $id = [string]$node.id
            if ($id -match 'summary:file:(?<path>.+)$') {
                $path = [string]$Matches.path
            }
        }

        if ([string]::IsNullOrWhiteSpace($path)) { continue }
        $normalized = $path.Replace('\\', '/')
        if ($normalized.StartsWith('./')) { $normalized = $normalized.Substring(2) }
        if (-not [string]::IsNullOrWhiteSpace($normalized)) {
            [void]$fileSet.Add($normalized)
        }
    }

    $riskTypes = @('incident', 'workflow_update', 'change_set', 'workflow_stats', 'trend_snapshot')
    $risks = New-Object System.Collections.Generic.List[string]
    foreach ($result in @($Results | Where-Object { $riskTypes -contains [string]$_.node.type })) {
        if ($risks.Count -ge 3) { break }
        $riskLabel = "{0}: {1}" -f [string]$result.node.type, [string]$result.node.title
        if ([string]::IsNullOrWhiteSpace($riskLabel)) { continue }
        $risks.Add($riskLabel)
    }

    $recommendedTests = New-Object System.Collections.Generic.List[string]
    $files = @($fileSet | Sort-Object)
    if (@($Results | Where-Object { [string]$_.node.type -eq 'test_signal' }).Count -gt 0) {
        $recommendedTests.Add('Run focused BDD tests for signaled scenarios')
    }
    $frontendRepoRoot = (Get-ConfiguredFrontendRepoRoot -ResolvedRoot (Get-Location).Path).Trim('/')
    $backendSourceRoot = (Get-ConfiguredBackendSourceRoot -ResolvedRoot (Get-Location).Path).Trim('/')
    if (@($files | Where-Object { $_ -match ('^' + [regex]::Escape($frontendRepoRoot) + '/') }).Count -gt 0) {
        $recommendedTests.Add('Run frontend Cucumber suite for impacted domain')
    }
    if (@($files | Where-Object { $_ -match ('^' + [regex]::Escape($backendSourceRoot) + '/') }).Count -gt 0) {
        $recommendedTests.Add('Run backend Reqnroll suite for impacted domain')
    }
    if ($recommendedTests.Count -eq 0 -and $files.Count -gt 0) {
        $recommendedTests.Add('Run focused tests for top files')
    }

    return [PSCustomObject]@{
        query = [string]$Query
        mode = [string]$RoutingProfile.mode
        query_type = [string]$RoutingProfile.query_type
        top_files = @($files | Select-Object -First 10)
        risks = @($risks | Select-Object -First 3)
        recommended_tests = @($recommendedTests | Select-Object -First 3)
        limit = [int]$Limit
    }
}

function New-AnswerContract {
    param(
        [object]$Output,
        [object]$Quality,
        [object]$RoutingProfile
    )

    $contextNodeIds = @($Output.context_window.nodes | ForEach-Object { [string]$_.id })
    $results = @($Output.results)
    $resultNodeTypes = @($results | ForEach-Object { [string]$_.node.type })
    $blockers = New-Object System.Collections.Generic.List[string]

    if ([int]$Output.result_count -le 0) {
        $blockers.Add('no-results')
    }

    foreach ($requiredType in @($RoutingProfile.required_types)) {
        if ($resultNodeTypes -notcontains [string]$requiredType) {
            $blockers.Add("missing-required-type:$requiredType")
        }
    }

    # For status telemetry queries we allow stale/non-decision-heavy contexts,
    # because many workflow nodes do not carry freshness or decision labels.
    if ([string]$RoutingProfile.query_type -ne 'status' -and [double]$Quality.freshness_hit_rate -lt 10.0) {
        $blockers.Add('low-freshness-hit-rate')
    }

    if ([string]$RoutingProfile.query_type -ne 'status' -and [double]$Quality.decision_grounding_rate -lt 5.0) {
        $blockers.Add('low-decision-grounding')
    }

    $nextStep = 'continue-with-current-context'
    if ($blockers.Count -gt 0) {
        $nextStep = 'refresh-rag-and-rerun-query'
    }
    elseif ([double]$Quality.context_waste_ratio -gt 80.0) {
        $nextStep = 'reduce-context-budget-or-limit'
    }

    return [PSCustomObject]@{
        intents = @($Quality.query_type, [string]$RoutingProfile.preferred_answer_mode)
        referenced_node_ids = $contextNodeIds
        blockers = @($blockers.ToArray())
        next_step = $nextStep
    }
}
