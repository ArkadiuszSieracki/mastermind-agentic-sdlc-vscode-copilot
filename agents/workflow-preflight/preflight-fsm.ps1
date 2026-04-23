Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Add-FsmChecks {
    param(
        [System.Collections.Generic.List[object]]$Checks,
        [string]$RepoRoot
    )
    $messages = New-Object System.Collections.Generic.List[string]
    $passed = $true
    $fsmPath = Join-Path $RepoRoot '.mastermind/workflow-fsm.json'
    $addFailure = {
        param([ref]$Passed, [System.Collections.Generic.List[string]]$Messages, [string]$Message)
        $Passed.Value = $false
        $Messages.Add($Message)
    }
    $ensureBoolProperty = {
        param([ref]$Passed, [System.Collections.Generic.List[string]]$Messages, $Contract, [string]$PropertyName, [string]$ErrorMessage)
        $propertyValue = $false
        if ($null -ne $Contract -and $null -ne $Contract.PSObject.Properties[$PropertyName]) { $propertyValue = [bool]$Contract.$PropertyName }
        if (-not $propertyValue) { & $addFailure $Passed $Messages $ErrorMessage }
    }
    $ensureExactStringProperty = {
        param([ref]$Passed, [System.Collections.Generic.List[string]]$Messages, $Contract, [string]$PropertyName, [string]$ExpectedValue, [string]$ErrorPrefix)
        $actualValue = [string]$Contract.$PropertyName
        if ($actualValue -ne $ExpectedValue) { & $addFailure $Passed $Messages "$ErrorPrefix '$ExpectedValue', obecnie: '$actualValue'." }
    }

    if (-not (Test-Path -Path $fsmPath)) {
        & $addFailure ([ref]$passed) $messages 'Brak pliku .mastermind/workflow-fsm.json.'
        $Checks.Add((New-CheckResult -Name 'fsm-config-static' -Passed $passed -Messages $messages))
        return
    }

    try {
        $fsm = (Get-Content -Path $fsmPath -Raw -ErrorAction Stop) | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        & $addFailure ([ref]$passed) $messages "Nie mozna sparsowac workflow-fsm.json: $($_.Exception.Message)"
        $Checks.Add((New-CheckResult -Name 'fsm-config-static' -Passed $passed -Messages $messages))
        return
    }

    foreach ($requiredProperty in @('states', 'allowed_transitions', 'acceptance_contract', 'grooming_completion_contract', 'qa_continuity_contract', 'powershell_execution_contract')) {
        if ($null -eq $fsm.PSObject.Properties[$requiredProperty]) { & $addFailure ([ref]$passed) $messages "Brak wymaganego pola: $requiredProperty" }
    }

    $powershellExecutionContract = $null
    if ($null -ne $fsm.PSObject.Properties['powershell_execution_contract']) { $powershellExecutionContract = $fsm.powershell_execution_contract }

    if ($null -eq $powershellExecutionContract) {
        & $addFailure ([ref]$passed) $messages 'Brak powershell_execution_contract.'
    }
    else {
        foreach ($requiredTrueProperty in @('require_preflight_before_instruction', 'require_isolated_runner', 'forbid_inline_powershell_execution', 'require_result_and_log_artifacts')) {
            & $ensureBoolProperty ([ref]$passed) $messages $powershellExecutionContract $requiredTrueProperty "powershell_execution_contract.$requiredTrueProperty musi byc true."
        }

        $defaultMode = [string]$powershellExecutionContract.isolated_runner_default_mode
        if ($defaultMode -cne 'detached') { & $addFailure ([ref]$passed) $messages "powershell_execution_contract.isolated_runner_default_mode musi byc 'detached', obecnie: '$defaultMode'." }

        $requiredPathSpecs = @(@{ Name = 'required_preflight_path'; Expected = '.github/agents/preflight-powershell-instruction.ps1' }, @{ Name = 'required_runner_path'; Expected = '.github/agents/invoke-isolated-powershell.ps1' })

        foreach ($pathSpec in $requiredPathSpecs) {
            $pathName = [string]$pathSpec.Name
            $expectedPath = [string]$pathSpec.Expected
            $actualPath = [string]$powershellExecutionContract.$pathName

            if ([string]::IsNullOrWhiteSpace($actualPath)) {
                & $addFailure ([ref]$passed) $messages "powershell_execution_contract.$pathName nie moze byc puste."
                continue
            }

            if ($actualPath -cne $expectedPath) { & $addFailure ([ref]$passed) $messages "powershell_execution_contract.$pathName musi byc literalnie '$expectedPath', obecnie: '$actualPath'." }

            $resolvedPath = Join-Path $RepoRoot $actualPath
            if (-not (Test-Path -Path $resolvedPath)) { & $addFailure ([ref]$passed) $messages "powershell_execution_contract.$pathName wskazuje na nieistniejaca sciezke: '$actualPath'." }
        }

        $requiredSummaryFieldsExpected = @('status', 'succeeded', 'message', 'error_type', 'error_message', 'duration_ms')
        $requiredSummaryFieldsActual = @()
        if ($null -ne $powershellExecutionContract.PSObject.Properties['required_summary_fields'] -and $null -ne $powershellExecutionContract.required_summary_fields) {
            $requiredSummaryFieldsActual = @($powershellExecutionContract.required_summary_fields | ForEach-Object { [string]$_ })
        }

        $summaryFieldDiff = Compare-Object -ReferenceObject $requiredSummaryFieldsExpected -DifferenceObject $requiredSummaryFieldsActual -CaseSensitive
        if ($requiredSummaryFieldsActual.Count -ne $requiredSummaryFieldsExpected.Count -or @($summaryFieldDiff).Count -gt 0) { & $addFailure ([ref]$passed) $messages 'powershell_execution_contract.required_summary_fields musi zawierac dokladnie: status, succeeded, message, error_type, error_message, duration_ms.' }
    }

    $acceptanceContract = $null
    if ($null -ne $fsm.PSObject.Properties['acceptance_contract']) { $acceptanceContract = $fsm.acceptance_contract }

    if ($null -eq $acceptanceContract) {
        & $addFailure ([ref]$passed) $messages 'Brak acceptance_contract.'
    }
    else {
        foreach ($stringRule in @(@{ Property = 'feedback_routing_rule'; Expected = 'all_feedback_to_grooming'; Prefix = 'acceptance_contract.feedback_routing_rule musi byc' }, @{ Property = 'implementation_condition'; Expected = 'pure_go_and_no_suggestions'; Prefix = 'acceptance_contract.implementation_condition musi byc' })) {
            & $ensureExactStringProperty ([ref]$passed) $messages $acceptanceContract $stringRule.Property $stringRule.Expected $stringRule.Prefix
        }
        & $ensureBoolProperty ([ref]$passed) $messages $acceptanceContract 'pure_go_must_be_exact_match' 'acceptance_contract.pure_go_must_be_exact_match musi byc true.'
    }

    $qaContinuityContract = $null
    if ($null -ne $fsm.PSObject.Properties['qa_continuity_contract']) { $qaContinuityContract = $fsm.qa_continuity_contract }

    if ($null -eq $qaContinuityContract) {
        & $addFailure ([ref]$passed) $messages 'Brak qa_continuity_contract.'
    }
    else {
        & $ensureBoolProperty ([ref]$passed) $messages $qaContinuityContract 'checkpoint_required' 'qa_continuity_contract.checkpoint_required musi byc true.'
        foreach ($stringRule in @(@{ Property = 'question_handling'; Expected = 'answer_inline_then_resume_phase'; Prefix = 'qa_continuity_contract.question_handling musi byc' }, @{ Property = 'feedback_handling'; Expected = 'route_to_grooming'; Prefix = 'qa_continuity_contract.feedback_handling musi byc' })) {
            & $ensureExactStringProperty ([ref]$passed) $messages $qaContinuityContract $stringRule.Property $stringRule.Expected $stringRule.Prefix
        }

        $checkpointFormat = [string]$qaContinuityContract.checkpoint_format
        if ([string]::IsNullOrWhiteSpace($checkpointFormat)) {
            & $addFailure ([ref]$passed) $messages 'qa_continuity_contract.checkpoint_format nie moze byc pusty.'
        }
        else {
            if ($checkpointFormat.IndexOf('ACTIVE PHASE', [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { & $addFailure ([ref]$passed) $messages "qa_continuity_contract.checkpoint_format musi zawierac token 'ACTIVE PHASE'." }
            if ($checkpointFormat.IndexOf('NEXT PHASE', [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { & $addFailure ([ref]$passed) $messages "qa_continuity_contract.checkpoint_format musi zawierac token 'NEXT PHASE'." }
        }
    }

    $states = @()
    if ($null -ne $fsm.PSObject.Properties['states'] -and $null -ne $fsm.states) { $states = @($fsm.states) }

    if ($states.Count -eq 0) {
        & $addFailure ([ref]$passed) $messages 'FSM states jest puste lub nie jest tablicą.'
    }
    else {
        $uniqueStates = @($states | Sort-Object -Unique)
        if ($uniqueStates.Count -ne $states.Count) { & $addFailure ([ref]$passed) $messages 'FSM states zawiera duplikaty – stany muszą być unikalne.' }
    }

    $transitions = @()
    if ($null -ne $fsm.PSObject.Properties['allowed_transitions'] -and $null -ne $fsm.allowed_transitions) { $transitions = @($fsm.allowed_transitions) }

    if ($transitions.Count -eq 0) {
        & $addFailure ([ref]$passed) $messages 'FSM allowed_transitions jest puste lub nie jest tablicą.'
    }
    else {
        $validStateSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($s in $states) { [void]$validStateSet.Add([string]$s) }
        [void]$validStateSet.Add('Blocked')

        for ($i = 0; $i -lt $transitions.Count; $i++) {
            $t = $transitions[$i]
            $tFrom = if ($null -ne $t.PSObject.Properties['from']) { [string]$t.from } else { $null }
            $tTo   = if ($null -ne $t.PSObject.Properties['to'])   { [string]$t.to }   else { $null }

            if ($null -eq $tFrom -or $null -eq $tTo) {
                & $addFailure ([ref]$passed) $messages "Transition[$i]: brak pola 'from' lub 'to' (from='$tFrom', to='$tTo')."
                continue
            }

            if ($tFrom -ne '*' -and -not $validStateSet.Contains($tFrom)) { & $addFailure ([ref]$passed) $messages "Transition[$i]: 'from' = '$tFrom' nie istnieje w states." }
            if (-not $validStateSet.Contains($tTo)) { & $addFailure ([ref]$passed) $messages "Transition[$i]: 'to' = '$tTo' nie istnieje w states (ani nie jest 'Blocked')." }
        }
    }

    $hasGroomingToBlocked = @($transitions | Where-Object { $_.from -eq 'Grooming' -and $_.to -eq 'Blocked' }).Count -gt 0
    if (-not $hasGroomingToBlocked) { & $addFailure ([ref]$passed) $messages 'Brak przejscia Grooming -> Blocked w allowed_transitions.' }
    $hasPlanToGrooming = @($transitions | Where-Object { $_.from -eq 'Plan + TODO' -and $_.to -eq 'Grooming' }).Count -gt 0
    if (-not $hasPlanToGrooming) { & $addFailure ([ref]$passed) $messages 'Brak przejscia Plan + TODO -> Grooming w allowed_transitions.' }

    $blockedTemplate = ''
    if ($null -ne $fsm.PSObject.Properties['blocked_message_template']) { $blockedTemplate = [string]$fsm.blocked_message_template }

    if ([string]::IsNullOrWhiteSpace($blockedTemplate)) { & $addFailure ([ref]$passed) $messages 'blocked_message_template jest puste lub nieustawione.' }
    if ($passed) { $messages.Add('FSM config jest kompletna i spelnia wymagane przejscia gate.') }

    $Checks.Add((New-CheckResult -Name 'fsm-config-static' -Passed $passed -Messages $messages))
}
