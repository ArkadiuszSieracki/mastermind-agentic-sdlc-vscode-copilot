Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:WorkflowPreflightScriptPath = Join-Path $PSScriptRoot '..\workflow-preflight.ps1'

function Get-WorkflowPreflightScriptPath {
    return $script:WorkflowPreflightScriptPath
}

function New-WorkflowFsmJson {
    param(
        [string]$FeedbackRoutingRule = 'all_feedback_to_grooming',
        [string]$ImplementationCondition = 'pure_go_and_no_suggestions',
        [bool]$PureGoMustBeExactMatch = $true,
        [bool]$CheckpointRequired = $true,
        [string]$QuestionHandling = 'answer_inline_then_resume_phase',
        [string]$FeedbackHandling = 'route_to_grooming',
        [string]$CheckpointFormat = 'ACTIVE PHASE and NEXT PHASE',
        [hashtable]$PowershellExecutionContract = $null,
        [object[]]$AllowedTransitions = $null,
        [string]$BlockedMessageTemplate = 'blocked'
    )

    if ($null -eq $AllowedTransitions) {
        $AllowedTransitions = @(
            @{ from = 'Scope'; to = 'Grooming' },
            @{ from = 'Grooming'; to = 'Blocked' },
            @{ from = 'Grooming'; to = 'Plan + TODO' },
            @{ from = 'Plan + TODO'; to = 'Grooming' },
            @{ from = 'Plan + TODO'; to = 'Implementacja' }
        )
    }

    if ($null -eq $PowershellExecutionContract) {
        $PowershellExecutionContract = @{
            require_preflight_before_instruction = $true
            require_isolated_runner = $true
            isolated_runner_default_mode = 'detached'
            forbid_inline_powershell_execution = $true
            required_preflight_path = '.github/agents/preflight-powershell-instruction.ps1'
            required_runner_path = '.github/agents/invoke-isolated-powershell.ps1'
            require_result_and_log_artifacts = $true
            required_summary_fields = @('status', 'succeeded', 'message', 'error_type', 'error_message', 'duration_ms')
        }
    }

    return ([ordered]@{
        states = @('Scope', 'Grooming', 'Plan + TODO', 'Implementacja', 'Review', 'Testy', 'Finalize', 'Blocked')
        allowed_transitions = $AllowedTransitions
        acceptance_contract = [ordered]@{
            feedback_routing_rule = $FeedbackRoutingRule
            implementation_condition = $ImplementationCondition
            pure_go_must_be_exact_match = $PureGoMustBeExactMatch
        }
        grooming_completion_contract = [ordered]@{
            required_fields = @('ryzyka', 'decyzje', 'DoD', 'kryterium testowe')
        }
        qa_continuity_contract = [ordered]@{
            checkpoint_required = $CheckpointRequired
            question_handling = $QuestionHandling
            feedback_handling = $FeedbackHandling
            checkpoint_format = $CheckpointFormat
        }
        powershell_execution_contract = $PowershellExecutionContract
        blocked_message_template = $BlockedMessageTemplate
    } | ConvertTo-Json -Depth 8)
}

function Initialize-WorkflowPreflightContractArtifacts {
    param([string]$WorkflowFsmJson = $null)

    foreach ($path in @('.\.mastermind', '.\.github\agents')) {
        New-Item -ItemType Directory -Path $path -Force | Out-Null
    }

    Set-Content -Path '.\.github\agents\preflight-powershell-instruction.ps1' -Value '# fixture preflight script'
    Set-Content -Path '.\.github\agents\invoke-isolated-powershell.ps1' -Value '# fixture runner script'

    if ($null -ne $WorkflowFsmJson) {
        Set-Content -Path '.\.mastermind\workflow-fsm.json' -Value $WorkflowFsmJson
    }
}

function Invoke-WorkflowPreflightJson {
    param(
        [string[]]$Paths = @(),
        [switch]$NoFailOnIssues
    )

    $params = @{
        EmitJson = $true
    }

    if (@($Paths).Count -gt 0) {
        $params.Paths = $Paths
    }

    if ($NoFailOnIssues) {
        $params.NoFailOnIssues = $true
    }

    return (& $script:WorkflowPreflightScriptPath @params | ConvertFrom-Json)
}