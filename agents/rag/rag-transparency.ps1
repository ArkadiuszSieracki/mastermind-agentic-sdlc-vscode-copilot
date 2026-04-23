Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Convert-ToTransparencyRawResult {
    param([object]$Result)

    if ($null -eq $Result -or $null -eq $Result.node) {
        return [PSCustomObject]@{
            id = ''
            type = ''
            domain = ''
            title = ''
            score = 0
            freshness = ''
            text = ''
            path = ''
        }
    }

    return [PSCustomObject]@{
        id = [string]$Result.node.id
        type = [string]$Result.node.type
        domain = [string]$Result.node.domain
        title = [string]$Result.node.title
        score = [int]$Result.score
        freshness = [string]$Result.freshness
        text = [string]$Result.node.text
        path = [string]$Result.node.path
    }
}

function Get-TransparencyVerdict {
    param(
        [object]$Quality,
        [object]$AnswerContract
    )

    $reasons = New-Object System.Collections.Generic.List[string]
    $blockers = @()
    if ($null -ne $AnswerContract -and $null -ne $AnswerContract.blockers) {
        $blockers = @($AnswerContract.blockers | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
    }

    if (@($blockers).Count -gt 0) {
        foreach ($blocker in $blockers) {
            $reasons.Add([string]$blocker)
        }
        return [PSCustomObject]@{
            verdict = 'block'
            rejected = $true
            reasons = @($reasons.ToArray())
        }
    }

    # Status queries skip freshness/grounding checks since workflow telemetry nodes often lack these signals
    $isStatusQuery = $null -ne $Quality -and [string]$Quality.query_type -eq 'status'

    if ($null -ne $Quality) {
        if (-not $isStatusQuery -and [double]$Quality.freshness_hit_rate -lt 20.0) {
            $reasons.Add('low-freshness-hit-rate')
        }
        if (-not $isStatusQuery -and [double]$Quality.decision_grounding_rate -lt 15.0) {
            $reasons.Add('low-decision-grounding')
        }
        if ([double]$Quality.context_waste_ratio -gt 90.0) {
            $reasons.Add('high-context-waste')
        }
    }

    if ($reasons.Count -eq 0) {
        return [PSCustomObject]@{
            verdict = 'pass'
            rejected = $false
            reasons = @()
        }
    }

    return [PSCustomObject]@{
        verdict = 'block'
        rejected = $true
        reasons = @($reasons.ToArray())
    }
}

function New-TransparencyContractV1 {
    param(
        [string]$Query,
        [string]$WorkflowPhase,
        [object]$Output,
        [object[]]$Results,
        [object]$Quality,
        [object]$AnswerContract,
        [string]$QueryHash
    )

    $rawResults = @($Results | ForEach-Object { Convert-ToTransparencyRawResult -Result $_ })
    $verdict = Get-TransparencyVerdict -Quality $Quality -AnswerContract $AnswerContract

    $acceptedResultIds = @()
    $rejectedResults = @()
    if ($verdict.rejected) {
        $rejectedResults = $rawResults
    }
    else {
        $acceptedResultIds = @($rawResults | ForEach-Object { [string]$_.id })
    }

    $topNodeIds = @($rawResults | Select-Object -First 5 | ForEach-Object { [string]$_.id })
    $nextStep = if ($verdict.rejected) { 'refresh-rag-and-rerun-query' } else { 'continue-with-current-context' }

    return [PSCustomObject]@{
        user_question = [string]$Query
        workflow_phase = [string]$WorkflowPhase
        answer_mode = if ($null -ne $Output) { [string]$Output.answer_mode } else { '' }
        raw_results = $rawResults
        fit_assessment = [PSCustomObject]@{
            query_type = if ($null -ne $Quality) { [string]$Quality.query_type } else { '' }
            actionable_hit = if ($null -ne $Quality) { [int]$Quality.actionable_hit } else { 0 }
            freshness_hit_rate = if ($null -ne $Quality) { [double]$Quality.freshness_hit_rate } else { 0.0 }
            decision_grounding_rate = if ($null -ne $Quality) { [double]$Quality.decision_grounding_rate } else { 0.0 }
            context_waste_ratio = if ($null -ne $Quality) { [double]$Quality.context_waste_ratio } else { 0.0 }
            verdict = [string]$verdict.verdict
            reasons = @($verdict.reasons)
        }
        rejection_policy = [PSCustomObject]@{
            enabled = $true
            min_freshness = 20
            min_grounding = 15
            max_waste = 90
        }
        rejected_results = $rejectedResults
        accepted_result_ids = $acceptedResultIds
        final_decision = [PSCustomObject]@{
            rejected = [bool]$verdict.rejected
            next_step = $nextStep
        }
        telemetry_ref = [PSCustomObject]@{
            query_hash = [string]$QueryHash
            top_node_ids = $topNodeIds
        }
    }
}

function Write-TransparencyTrace {
    param(
        [string]$Path,
        [object]$Contract
    )

    if ([string]::IsNullOrWhiteSpace($Path) -or $null -eq $Contract) {
        return
    }

    $traceDir = Split-Path -Parent $Path
    if (-not [string]::IsNullOrWhiteSpace($traceDir) -and -not (Test-Path $traceDir)) {
        New-Item -ItemType Directory -Path $traceDir -Force | Out-Null
    }

    $entry = [PSCustomObject]@{
        date = (Get-Date).ToString('s')
        query_hash = [string]$Contract.telemetry_ref.query_hash
        user_question = [string]$Contract.user_question
        workflow_phase = [string]$Contract.workflow_phase
        answer_mode = [string]$Contract.answer_mode
        verdict = [string]$Contract.fit_assessment.verdict
        rejected = [bool]$Contract.final_decision.rejected
        reasons = @($Contract.fit_assessment.reasons)
        raw_results_count = @($Contract.raw_results).Count
        accepted_result_ids = @($Contract.accepted_result_ids)
        top_node_ids = @($Contract.telemetry_ref.top_node_ids)
    }

    $json = $entry | ConvertTo-Json -Depth 6 -Compress
    Add-Content -Path $Path -Value $json
}
