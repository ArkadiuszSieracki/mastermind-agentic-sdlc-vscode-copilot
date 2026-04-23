Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-OrAddFileNodeForChangeSet {
    param(
        [object]$State,
        [string]$ResolvedRoot,
        [string]$Path,
        [string]$Domain
    )

    $fileId = "file:$Path"
    if ($State.nodeMap.ContainsKey($fileId)) {
        return $fileId
    }

    $absolute = Join-Path $ResolvedRoot $Path
    $hash = Get-FileContentHash -Path $absolute
    Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $fileId -Type 'code_file' -Title $Path -Text "referenced-file=$Path; domain=$Domain; source=change-set; indexed=true" -Domain $Domain -Path $Path -Tags @('code', 'change-set-ref') -Metadata @{ hash = $hash })
    return $fileId
}

function Add-WorkflowKnowledgeNodes {
    param(
        [object]$State,
        [string]$ResolvedRoot,
        [string]$MetricsPath,
        [string]$SummaryPath
    )

    if (-not (Test-Path $SummaryPath)) {
        return
    }

    $metricsByIteration = @{}
    if (Test-Path $MetricsPath) {
        foreach ($metric in (Import-Csv -Path $MetricsPath)) {
            $metricsByIteration[[string]$metric.iteration_id] = $metric
        }
    }

    $domainRows = @{}
    foreach ($summary in (Import-Csv -Path $SummaryPath)) {
        $iterationId = [string]$summary.iteration_id
        if ([string]::IsNullOrWhiteSpace($iterationId)) { continue }

        $rawDomain = if ($summary.domain) { [string]$summary.domain } else { 'general' }
        $domain = if ($rawDomain -match '[/\\]') { Get-DomainFromRelativePath -RelativePath $rawDomain } else { $rawDomain }
        $domainId = "domain:$domain"
        $iterationNodeId = "iteration:$iterationId"

        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $domainId -Type 'domain' -Title $domain -Text 'Domain node' -Domain $domain)
        if (-not $State.nodeMap.ContainsKey($iterationNodeId)) {
            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $iterationNodeId -Type 'iteration' -Title $iterationId -Text 'Workflow iteration (knowledge only)' -Domain $domain -Tags @('workflow', 'iteration'))
            Add-Edge -EdgeList $State.edges -From $iterationNodeId -Relation 'in_domain' -To $domainId
        }

        if (-not $domainRows.ContainsKey($domain)) { $domainRows[$domain] = New-Object System.Collections.Generic.List[object] }
        $domainRows[$domain].Add($summary)

        $changeSetFiles = @(Get-ChangedFilesForDate -ResolvedRoot $ResolvedRoot -Date ([string]$summary.date) -Domain $domain)
        $changeSetNodeId = "change_set:iteration:$iterationId"
        $changeSetText = if ($changeSetFiles.Count -gt 0) { "files=$($changeSetFiles.Count); top=$($changeSetFiles[0])" } else { 'files=0; source=git-date-heuristic' }
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $changeSetNodeId -Type 'change_set' -Title "Change set $iterationId" -Text $changeSetText -Domain $domain -Tags @('workflow', 'change-set') -Metadata @{ date = [string]$summary.date; file_count = $changeSetFiles.Count; source = 'git-date-heuristic' })
        Add-Edge -EdgeList $State.edges -From $iterationNodeId -Relation 'has_change_set' -To $changeSetNodeId

        foreach ($filePath in $changeSetFiles) {
            $fileId = Get-OrAddFileNodeForChangeSet -State $State -ResolvedRoot $ResolvedRoot -Path $filePath -Domain $domain
            Add-Edge -EdgeList $State.edges -From $changeSetNodeId -Relation 'includes_file' -To $fileId
        }

        $metric = if ($metricsByIteration.ContainsKey($iterationId)) { $metricsByIteration[$iterationId] } else { $null }
        $passedRuns = if ($null -ne $metric -and $metric.passed_validation_runs) { [int]$metric.passed_validation_runs } else { 0 }
        $allRuns = if ($null -ne $metric -and $metric.all_validation_runs) { [int]$metric.all_validation_runs } else { 0 }
        $preflightPassed = if ($null -ne $metric -and $metric.preflight_checks_passed) { [int]$metric.preflight_checks_passed } else { 0 }
        $preflightTotal = if ($null -ne $metric -and $metric.preflight_checks_total) { [int]$metric.preflight_checks_total } else { 0 }
        $status = if ($allRuns -gt 0 -and $passedRuns -eq $allRuns -and ($preflightTotal -eq 0 -or $preflightPassed -eq $preflightTotal)) { 'pass' } else { 'warn' }

        $testSignalId = "test_signal:iteration:$iterationId"
        $testText = "validation=$passedRuns/$allRuns | preflight=$preflightPassed/$preflightTotal | status=$status"
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $testSignalId -Type 'test_signal' -Title "Test signal $iterationId" -Text $testText -Domain $domain -Tags @('workflow', 'test-signal') -Metadata @{ status = $status })
        Add-Edge -EdgeList $State.edges -From $iterationNodeId -Relation 'has_test_signal' -To $testSignalId

        $mainFriction = if ($summary.main_friction_driver) { [string]$summary.main_friction_driver } else { 'none' }
        $failedValidations = if ($null -ne $metric -and $metric.failed_validations) { [int]$metric.failed_validations } else { 0 }
        $reworkLoops = if ($null -ne $metric -and $metric.rework_loops) { [int]$metric.rework_loops } else { 0 }
        $isIncident = ($failedValidations -gt 0 -or $reworkLoops -gt 0 -or ($mainFriction -ne 'none' -and $mainFriction -ne 'unknown' -and $mainFriction -ne 'NA'))

        if ($isIncident) {
            $incidentId = "incident:iteration:$iterationId"
            $incidentText = "friction=$mainFriction | failed_validations=$failedValidations | rework_loops=$reworkLoops"
            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $incidentId -Type 'incident' -Title "Incident $iterationId" -Text $incidentText -Domain $domain -Tags @('workflow', 'incident'))
            Add-Edge -EdgeList $State.edges -From $iterationNodeId -Relation 'had_incident' -To $incidentId

            if ($mainFriction -ne 'none' -and $mainFriction -ne 'unknown' -and $mainFriction -ne 'NA') {
                $frictionId = "friction:$mainFriction"
                Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $frictionId -Type 'friction_driver' -Title $mainFriction -Text 'Workflow friction signal')
                Add-Edge -EdgeList $State.edges -From $incidentId -Relation 'caused_by_friction' -To $frictionId
            }
        }
    }

    foreach ($domain in $domainRows.Keys) {
        $ownershipRecommendation = Get-OwnershipProfile -Domain $domain
        $ownershipId = "ownership:domain:$domain"
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $ownershipId -Type 'ownership_profile' -Title "Ownership $domain" -Text 'Recommended agents and skills for domain' -Domain $domain -Tags @('workflow', 'ownership'))
        Add-Edge -EdgeList $State.edges -From $ownershipId -Relation 'owns_domain' -To "domain:$domain"

        foreach ($agentName in $ownershipRecommendation.agents) {
            $agentId = "agent:$agentName"
            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $agentId -Type 'agent' -Title $agentName -Text 'Recommended agent')
            Add-Edge -EdgeList $State.edges -From $ownershipId -Relation 'recommends_agent' -To $agentId
        }

        foreach ($skillName in $ownershipRecommendation.skills) {
            $skillId = "skill:$skillName"
            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $skillId -Type 'skill' -Title $skillName -Text 'Recommended skill')
            Add-Edge -EdgeList $State.edges -From $ownershipId -Relation 'recommends_skill' -To $skillId
        }

        $rows = @($domainRows[$domain].ToArray())
        if ($rows.Count -eq 0) { continue }

        $avgWfi = [Math]::Round((($rows | ForEach-Object { Convert-PercentStringToNumber -Value ([string]$_.wfi) } | Measure-Object -Average).Average), 2)
        $avgVpr = [Math]::Round((($rows | ForEach-Object { Convert-PercentStringToNumber -Value ([string]$_.vpr) } | Measure-Object -Average).Average), 2)
        $avgPfr = [Math]::Round((($rows | ForEach-Object { Convert-PercentStringToNumber -Value ([string]$_.pfr) } | Measure-Object -Average).Average), 2)
        $avgSrr = [Math]::Round((($rows | ForEach-Object { Convert-PercentStringToNumber -Value ([string]$_.srr) } | Measure-Object -Average).Average), 2)

        $trendId = "trend:domain:$domain"
        $trendText = "window=$($rows.Count) | avg_wfi=${avgWfi}% | avg_vpr=${avgVpr}% | avg_pfr=${avgPfr}% | avg_srr=${avgSrr}%"
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $trendId -Type 'trend_snapshot' -Title "Trend $domain" -Text $trendText -Domain $domain -Tags @('workflow', 'trend') -Metadata @{ sample = $rows.Count })
        Add-Edge -EdgeList $State.edges -From $trendId -Relation 'trend_for_domain' -To "domain:$domain"
    }

}

function Connect-WorkflowCrossLinks {
    param([object]$State)

    $decisionNodes = @($State.nodes.ToArray() | Where-Object { $_.type -eq 'decision' })
    $featureFileNodes = @($State.nodes.ToArray() | Where-Object { $_.type -eq 'feature' })
    foreach ($changeSet in @($State.nodes.ToArray() | Where-Object { $_.type -eq 'change_set' })) {
        $csDomain = $changeSet.domain
        foreach ($decision in $decisionNodes) {
            if ($decision.domain -eq $csDomain -or $decision.domain -eq 'general') {
                Add-Edge -EdgeList $State.edges -From $changeSet.id -Relation 'related_to_decision' -To $decision.id
            }
        }
        foreach ($featureFile in $featureFileNodes) {
            if ($featureFile.domain -eq $csDomain) {
                Add-Edge -EdgeList $State.edges -From $changeSet.id -Relation 'touched_feature' -To $featureFile.id
            }
        }
    }
}
