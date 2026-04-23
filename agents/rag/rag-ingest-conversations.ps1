Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Add-WorkflowAugmentationNodes {
    param(
        [object]$State,
        [string]$MetricsPath,
        [string]$SummaryPath,
        [string]$ChatLogPath = '',
        [string]$RequirementCapturePath = '',
        [string]$PowerShellExecutionHistoryPath = ''
    )

    if (-not (Test-Path $SummaryPath)) {
        return
    }

    $metricsByIteration = @{}
    if (Test-Path $MetricsPath) {
        foreach ($metric in (Import-Csv -Path $MetricsPath)) {
            $metricsByIteration[$metric.iteration_id] = $metric
        }
    }

    foreach ($summary in (Import-Csv -Path $SummaryPath)) {
        $iterationId = [string]$summary.iteration_id
        if ([string]::IsNullOrWhiteSpace($iterationId)) { continue }

        $domain = if ($summary.domain) { [string]$summary.domain } else { 'general' }
        $domainId = "domain:$domain"
        $iterationNodeId = "iteration:$iterationId"

        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $domainId -Type 'domain' -Title $domain -Text 'Domain node' -Domain $domain)

        if (-not $State.nodeMap.ContainsKey($iterationNodeId)) {
            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $iterationNodeId -Type 'iteration' -Title $iterationId -Text 'Workflow iteration (summary only)' -Domain $domain -Tags @('workflow', 'iteration'))
            Add-Edge -EdgeList $State.edges -From $iterationNodeId -Relation 'in_domain' -To $domainId
        }

        $conversationNodeId = "conversation:iteration:$iterationId"
        $conversationText = if ($summary.short_report) { [string]$summary.short_report } else { 'No summary report' }
        $conversationNode = New-Node -Id $conversationNodeId -Type 'conversation' -Title "Conversation $iterationId" -Text $conversationText -Domain $domain -Tags @('conversation', 'workflow') -Metadata @{
            date = if ($summary.date) { [string]$summary.date } else { '' }
            source = 'workflow-summary-log'
        }
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node $conversationNode
        Add-Edge -EdgeList $State.edges -From $conversationNodeId -Relation 'summarizes_iteration' -To $iterationNodeId
        Add-Edge -EdgeList $State.edges -From $conversationNodeId -Relation 'in_domain' -To $domainId

        $updateNodeId = "workflow_update:$iterationId"
        $updateText = @(
            "main_friction=$([string]$summary.main_friction_driver)",
            "next_improvement=$([string]$summary.next_improvement)",
            "report=$conversationText"
        ) -join ' | '
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $updateNodeId -Type 'workflow_update' -Title "Workflow update $iterationId" -Text $updateText -Domain $domain -Tags @('workflow', 'update'))
        Add-Edge -EdgeList $State.edges -From $iterationNodeId -Relation 'has_update' -To $updateNodeId

        $metric = if ($metricsByIteration.ContainsKey($iterationId)) { $metricsByIteration[$iterationId] } else { $null }
        $statsText = if ($null -ne $metric) {
            @(
                "wfi=$([string]$metric.wfi)",
                "vpr=$([string]$metric.vpr)",
                "fpy=$([string]$metric.fpy)",
                "pfr=$([string]$metric.pfr)",
                "srr=$([string]$metric.srr)",
                "prb=$([string]$metric.prb)"
            ) -join ' | '
        }
        else {
            @(
                "wfi=$([string]$summary.wfi)",
                "vpr=$([string]$summary.vpr)",
                "fpy=$([string]$summary.fpy)",
                "pfr=$([string]$summary.pfr)",
                "srr=$([string]$summary.srr)",
                "prb=$([string]$summary.prb)"
            ) -join ' | '
        }

        $statsNodeId = "workflow_stats:$iterationId"
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $statsNodeId -Type 'workflow_stats' -Title "Workflow stats $iterationId" -Text $statsText -Domain $domain -Tags @('workflow', 'stats'))
        Add-Edge -EdgeList $State.edges -From $iterationNodeId -Relation 'has_stats' -To $statsNodeId
    }

    if (-not [string]::IsNullOrWhiteSpace($ChatLogPath) -and (Test-Path $ChatLogPath)) {
        $lineIndex = 0
        foreach ($rawLine in (Get-Content -Path $ChatLogPath)) {
            $lineIndex += 1
            if ([string]::IsNullOrWhiteSpace($rawLine)) { continue }

            $entry = $null
            try {
                $entry = $rawLine | ConvertFrom-Json
            }
            catch {
                continue
            }

            $iterationId = if ($entry.iteration_id) { [string]$entry.iteration_id } else { '' }
            if ([string]::IsNullOrWhiteSpace($iterationId)) { continue }

            $domain = if ($entry.domain) { [string]$entry.domain } else { 'general' }
            $domainId = "domain:$domain"
            $iterationNodeId = "iteration:$iterationId"
            $conversationNodeId = "conversation:iteration:$iterationId"
            $turnIndex = if ($entry.turn_index) { [int]$entry.turn_index } else { $lineIndex }
            $role = if ($entry.role) { [string]$entry.role } else { 'unknown' }
            $message = if ($entry.message) { [string]$entry.message } else { '' }

            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $domainId -Type 'domain' -Title $domain -Text 'Domain node' -Domain $domain)
            if (-not $State.nodeMap.ContainsKey($iterationNodeId)) {
                Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $iterationNodeId -Type 'iteration' -Title $iterationId -Text 'Workflow iteration (chat only)' -Domain $domain -Tags @('workflow', 'iteration'))
                Add-Edge -EdgeList $State.edges -From $iterationNodeId -Relation 'in_domain' -To $domainId
            }

            if (-not $State.nodeMap.ContainsKey($conversationNodeId)) {
                Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $conversationNodeId -Type 'conversation' -Title "Conversation $iterationId" -Text 'Detailed conversation log' -Domain $domain -Tags @('conversation', 'workflow') -Metadata @{ source = 'workflow-chat-log' })
                Add-Edge -EdgeList $State.edges -From $conversationNodeId -Relation 'summarizes_iteration' -To $iterationNodeId
                Add-Edge -EdgeList $State.edges -From $conversationNodeId -Relation 'in_domain' -To $domainId
            }

            $turnNodeId = "conversation_turn:${iterationId}:$turnIndex"
            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $turnNodeId -Type 'conversation_turn' -Title "Turn $turnIndex ($role)" -Text $message -Domain $domain -Tags @('conversation', 'turn', $role) -Metadata @{
                role = $role
                timestamp = if ($entry.timestamp) { [string]$entry.timestamp } else { '' }
                iteration_id = $iterationId
                turn_index = $turnIndex
            })
            Add-Edge -EdgeList $State.edges -From $conversationNodeId -Relation 'has_turn' -To $turnNodeId
            Add-Edge -EdgeList $State.edges -From $turnNodeId -Relation 'in_domain' -To $domainId
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($RequirementCapturePath) -and (Test-Path $RequirementCapturePath)) {
        $lineIndex = 0
        foreach ($rawLine in (Get-Content -Path $RequirementCapturePath)) {
            $lineIndex += 1
            if ([string]::IsNullOrWhiteSpace($rawLine)) { continue }

            $entry = $null
            try {
                $entry = $rawLine | ConvertFrom-Json
            }
            catch {
                continue
            }

            $iterationId = if ($entry.iteration_id) { [string]$entry.iteration_id } else { '' }
            if ([string]::IsNullOrWhiteSpace($iterationId)) { continue }

            $domain = if ($entry.domain) { [string]$entry.domain } else { 'general' }
            $domainId = "domain:$domain"
            $iterationNodeId = "iteration:$iterationId"
            $conversationNodeId = "conversation:iteration:$iterationId"

            $captureText = ''
            if ($null -ne $entry.PSObject.Properties['normalized_prompt'] -and $entry.normalized_prompt) {
                $captureText = [string]$entry.normalized_prompt
            }
            elseif ($null -ne $entry.PSObject.Properties['prompt_text'] -and $entry.prompt_text) {
                $captureText = [string]$entry.prompt_text
            }

            if ([string]::IsNullOrWhiteSpace($captureText)) { continue }

            $captureToken = if ($null -ne $entry.PSObject.Properties['capture_id'] -and $entry.capture_id) {
                [string]$entry.capture_id
            }
            elseif ($null -ne $entry.PSObject.Properties['instruction_hash'] -and $entry.instruction_hash) {
                [string]$entry.instruction_hash
            }
            else {
                [string]$lineIndex
            }
            $captureToken = [regex]::Replace($captureToken, '[^a-zA-Z0-9:_\-]', '_')
            $captureNodeId = "requirement_capture:${iterationId}:$captureToken"

            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $domainId -Type 'domain' -Title $domain -Text 'Domain node' -Domain $domain)

            if (-not $State.nodeMap.ContainsKey($iterationNodeId)) {
                Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $iterationNodeId -Type 'iteration' -Title $iterationId -Text 'Workflow iteration (requirement capture only)' -Domain $domain -Tags @('workflow', 'iteration'))
                Add-Edge -EdgeList $State.edges -From $iterationNodeId -Relation 'in_domain' -To $domainId
            }

            if (-not $State.nodeMap.ContainsKey($conversationNodeId)) {
                Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $conversationNodeId -Type 'conversation' -Title "Conversation $iterationId" -Text 'Requirement capture conversation' -Domain $domain -Tags @('conversation', 'workflow') -Metadata @{ source = 'requirement-capture-log' })
                Add-Edge -EdgeList $State.edges -From $conversationNodeId -Relation 'summarizes_iteration' -To $iterationNodeId
                Add-Edge -EdgeList $State.edges -From $conversationNodeId -Relation 'in_domain' -To $domainId
            }

            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $captureNodeId -Type 'requirement_capture' -Title "Requirement capture $iterationId" -Text $captureText -Domain $domain -Tags @('workflow', 'requirement_capture') -Metadata @{
                    timestamp = if ($null -ne $entry.PSObject.Properties['timestamp'] -and $entry.timestamp) { [string]$entry.timestamp } else { '' }
                    iteration_id = $iterationId
                    domain = $domain
                    acceptance_marker = if ($null -ne $entry.PSObject.Properties['acceptance_marker'] -and $entry.acceptance_marker) { [string]$entry.acceptance_marker } else { '' }
                })

            Add-Edge -EdgeList $State.edges -From $conversationNodeId -Relation 'captures_requirement' -To $captureNodeId
            Add-Edge -EdgeList $State.edges -From $iterationNodeId -Relation 'has_requirement_capture' -To $captureNodeId
            Add-Edge -EdgeList $State.edges -From $captureNodeId -Relation 'in_domain' -To $domainId
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($PowerShellExecutionHistoryPath) -and (Test-Path $PowerShellExecutionHistoryPath)) {
        $lineIndex = 0
        foreach ($rawLine in (Get-Content -Path $PowerShellExecutionHistoryPath)) {
            $lineIndex += 1
            if ([string]::IsNullOrWhiteSpace($rawLine)) { continue }

            $entry = $null
            try {
                $entry = $rawLine | ConvertFrom-Json
            }
            catch {
                continue
            }

            $timestamp = if ($null -ne $entry.PSObject.Properties['timestamp'] -and $entry.timestamp) { [string]$entry.timestamp } else { '' }
            $scriptToken = if ([string]::IsNullOrWhiteSpace($timestamp) -eq $false) {
                $timestamp
            }
            elseif ($null -ne $entry.PSObject.Properties['instruction_hash'] -and $entry.instruction_hash) {
                [string]$entry.instruction_hash
            }
            else {
                [string]$lineIndex
            }
            $scriptToken = [regex]::Replace($scriptToken, '[^a-zA-Z0-9:_\-]', '_')
            $scriptNodeId = "script_execution:$scriptToken"

            $domain = 'general'
            if ($null -ne $entry.PSObject.Properties['domain'] -and $entry.domain) {
                $domain = [string]$entry.domain
            }

            $iterationId = ''
            if ($null -ne $entry.PSObject.Properties['iteration_id'] -and $entry.iteration_id) {
                $iterationId = [string]$entry.iteration_id
            }
            elseif ($null -ne $entry.PSObject.Properties['lambda_name'] -and $entry.lambda_name -and ([string]$entry.lambda_name -match '(it-[a-zA-Z0-9_\-]+)')) {
                $iterationId = [string]$Matches[1]
            }

            if (-not [string]::IsNullOrWhiteSpace($iterationId)) {
                $candidateIterationNodeId = "iteration:$iterationId"
                if ($State.nodeMap.ContainsKey($candidateIterationNodeId)) {
                    $existingIterationNode = $State.nodeMap[$candidateIterationNodeId]
                    if ($existingIterationNode -and $existingIterationNode.domain) {
                        $domain = [string]$existingIterationNode.domain
                    }
                }

                $candidateDomain = "domain:$domain"
                Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $candidateDomain -Type 'domain' -Title $domain -Text 'Domain node' -Domain $domain)

                if (-not $State.nodeMap.ContainsKey($candidateIterationNodeId)) {
                    Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $candidateIterationNodeId -Type 'iteration' -Title $iterationId -Text 'Workflow iteration (script execution only)' -Domain $domain -Tags @('workflow', 'iteration'))
                    Add-Edge -EdgeList $State.edges -From $candidateIterationNodeId -Relation 'in_domain' -To $candidateDomain
                }
            }

            $domainId = "domain:$domain"
            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $domainId -Type 'domain' -Title $domain -Text 'Domain node' -Domain $domain)

                $scriptText = if ($null -ne $entry.PSObject.Properties['message'] -and $entry.message) { [string]$entry.message } else { 'PowerShell execution history entry' }

                Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $scriptNodeId -Type 'script_execution' -Title 'PowerShell script execution' -Text $scriptText -Domain $domain -Tags @('workflow', 'script_execution', 'powershell') -Metadata @{
                    lambda_name = if ($null -ne $entry.PSObject.Properties['lambda_name'] -and $entry.lambda_name) { [string]$entry.lambda_name } else { '' }
                    mode = if ($null -ne $entry.PSObject.Properties['mode'] -and $entry.mode) { [string]$entry.mode } else { '' }
                    status = if ($null -ne $entry.PSObject.Properties['status'] -and $entry.status) { [string]$entry.status } else { '' }
                    succeeded = if ($null -ne $entry.PSObject.Properties['succeeded'] -and $null -ne $entry.succeeded) { [bool]$entry.succeeded } else { $false }
                    duration_ms = if ($null -ne $entry.PSObject.Properties['duration_ms'] -and $null -ne $entry.duration_ms) { [int]$entry.duration_ms } else { 0 }
                    error_type = if ($null -ne $entry.PSObject.Properties['error_type'] -and $entry.error_type) { [string]$entry.error_type } else { '' }
                    instruction_hash = if ($null -ne $entry.PSObject.Properties['instruction_hash'] -and $entry.instruction_hash) { [string]$entry.instruction_hash } else { '' }
                    timestamp = $timestamp
                })

            Add-Edge -EdgeList $State.edges -From $scriptNodeId -Relation 'in_domain' -To $domainId

            if (-not [string]::IsNullOrWhiteSpace($iterationId)) {
                $iterationNodeId = "iteration:$iterationId"
                Add-Edge -EdgeList $State.edges -From $iterationNodeId -Relation 'has_script_execution' -To $scriptNodeId
            }
        }
    }
}
