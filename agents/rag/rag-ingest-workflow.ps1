Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Add-GuardNodes {
    param([object]$State)

    foreach ($guard in $State.guardChecks) {
        $node = New-Node -Id "guard:$guard" -Type 'guard_check' -Title $guard -Text 'Preflight guard check'
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node $node
    }
}

function Add-SkillNodes {
    param(
        [object]$State,
        [string[]]$SkillsRoots,
        [string]$ResolvedRoot
    )

    $skillFiles = @()
    foreach ($skillsRoot in @($SkillsRoots)) {
        if ([string]::IsNullOrWhiteSpace($skillsRoot)) {
            continue
        }

        $resolvedSkillsRoot = if ([System.IO.Path]::IsPathRooted($skillsRoot)) {
            $skillsRoot
        }
        else {
            Join-Path $ResolvedRoot $skillsRoot
        }

        if (-not (Test-Path $resolvedSkillsRoot)) {
            continue
        }

        $skillFiles += @(Get-ChildItem -Path $resolvedSkillsRoot -Recurse -File -Filter 'SKILL.md')
    }

    foreach ($skillFile in $skillFiles) {
        $raw = Get-Content -Path $skillFile.FullName -Raw
        $frontMatter = Parse-FrontMatter -RawContent $raw
        $name = if ($frontMatter.ContainsKey('name')) {
            $frontMatter['name']
        }
        else {
            [System.IO.Path]::GetFileName([System.IO.Path]::GetDirectoryName($skillFile.FullName))
        }

        $description = if ($frontMatter.ContainsKey('description')) { $frontMatter['description'] } else { '' }
        $relative = To-RelativePath -Root $ResolvedRoot -Path $skillFile.FullName
        $node = New-Node -Id "skill:$name" -Type 'skill' -Title $name -Text $description -Path $relative -Tags @('skill')
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node $node
    }
}

function Add-AgentNodes {
    param(
        [object]$State,
        [string[]]$AgentsRoots,
        [string]$ResolvedRoot
    )

    $agentFiles = @()
    foreach ($agentsRoot in @($AgentsRoots)) {
        if ([string]::IsNullOrWhiteSpace($agentsRoot)) {
            continue
        }

        $resolvedAgentsRoot = if ([System.IO.Path]::IsPathRooted($agentsRoot)) {
            $agentsRoot
        }
        else {
            Join-Path $ResolvedRoot $agentsRoot
        }

        if (-not (Test-Path $resolvedAgentsRoot)) {
            continue
        }

        $agentFiles += @(Get-ChildItem -Path $resolvedAgentsRoot -File -Filter '*.agent.md')
    }

    foreach ($agentFile in $agentFiles) {
        $raw = Get-Content -Path $agentFile.FullName -Raw
        $frontMatter = Parse-FrontMatter -RawContent $raw
        $name = if ($frontMatter.ContainsKey('name')) {
            $frontMatter['name']
        }
        else {
            [System.IO.Path]::GetFileNameWithoutExtension($agentFile.Name)
        }

        $description = if ($frontMatter.ContainsKey('description')) { $frontMatter['description'] } else { '' }
        $relative = To-RelativePath -Root $ResolvedRoot -Path $agentFile.FullName
        $node = New-Node -Id "agent:$name" -Type 'agent' -Title $name -Text $description -Path $relative -Tags @('agent')
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node $node
    }
}

function Add-WorkflowNodes {
    param(
        [object]$State,
        [string]$MetricsPath,
        [string]$SummaryPath
    )

    $summaryByIteration = @{}
    if (Test-Path $SummaryPath) {
        foreach ($summary in (Import-Csv -Path $SummaryPath)) {
            $summaryByIteration[$summary.iteration_id] = $summary
        }
    }

    if (-not (Test-Path $MetricsPath)) {
        return
    }

    foreach ($row in (Import-Csv -Path $MetricsPath)) {
        $iterationId = $row.iteration_id
        $domain = $row.domain
        $domainId = "domain:$domain"
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $domainId -Type 'domain' -Title $domain -Text 'Domain node' -Domain $domain)

        $summaryText = if ($summaryByIteration.ContainsKey($iterationId)) { $summaryByIteration[$iterationId].short_report } else { '' }
        $iterationText = @(
            "WFI=$($row.wfi)",
            "VPR=$($row.vpr)",
            "PFR=$($row.pfr)",
            "SRR=$($row.srr)",
            "friction=$($row.main_friction_driver)",
            "next=$($row.next_improvement)",
            "summary=$summaryText"
        ) -join ' | '

        $iterationNode = New-Node -Id "iteration:$iterationId" -Type 'iteration' -Title $iterationId -Text $iterationText -Domain $domain -Tags @('workflow', 'iteration') -Metadata @{
            date = $row.date
            wfi = $row.wfi
            vpr = $row.vpr
            pfr = $row.pfr
            srr = $row.srr
            completed_tasks = $row.completed_tasks
        }
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node $iterationNode
        Add-Edge -EdgeList $State.edges -From $iterationNode.id -Relation 'in_domain' -To $domainId

        if (-not [string]::IsNullOrWhiteSpace($row.main_friction_driver) -and $row.main_friction_driver -ne 'none' -and $row.main_friction_driver -ne 'NA') {
            $frictionId = "friction:$($row.main_friction_driver)"
            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $frictionId -Type 'friction_driver' -Title $row.main_friction_driver -Text 'Workflow friction signal')
            Add-Edge -EdgeList $State.edges -From $iterationNode.id -Relation 'had_friction' -To $frictionId
        }

        if (-not [string]::IsNullOrWhiteSpace($row.skills_usage_map) -and $row.skills_usage_map -ne 'NA') {
            foreach ($part in $row.skills_usage_map.Split('|')) {
                if ($part -notmatch '^([^:]+):(\d+)$') { continue }
                $skillId = "skill:$($Matches[1].Trim())"
                Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $skillId -Type 'skill' -Title $Matches[1].Trim() -Text 'Skill used in workflow')
                Add-Edge -EdgeList $State.edges -From $iterationNode.id -Relation 'used_skill' -To $skillId -Metadata @{ count = [int]$Matches[2] }
            }
        }

        if (-not [string]::IsNullOrWhiteSpace($row.preflight_checks_total) -and $row.preflight_checks_total -ne 'NA') {
            foreach ($guard in $State.guardChecks) {
                Add-Edge -EdgeList $State.edges -From $iterationNode.id -Relation 'validated_by_guard' -To "guard:$guard"
            }
        }
    }
}
