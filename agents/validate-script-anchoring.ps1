param(
    [string]$ProjectRoot = '.',
    [string]$RulesPath = '.github/agents/script-anchoring-rules.json',
    [switch]$EmitJson,
    [switch]$IncludeTests = $true,
    [switch]$FailOnMissing = $true
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$startedAt = Get-Date
$summary = [ordered]@{
    status = 'fail'
    succeeded = $false
    message = 'Script anchoring validation failed.'
    error_type = ''
    error_message = ''
    duration_ms = 0
    project_root = ''
    rules_path = ''
    counts = [ordered]@{
        total_scripts = 0
        evaluated_scripts = 0
        matched_scripts = 0
        missing_scripts = 0
        unknown_skill_references = 0
        policy_violations = 0
    }
    missing_scripts = @()
    unknown_skill_references = @()
    policy_violations = @()
    anchored_scripts = @()
    complexity_metrics = [ordered]@{
        agents = [ordered]@{
            total_files = 0
            green = 0
            yellow = 0
            red = 0
        }
        skills = [ordered]@{
            total_files = 0
            green = 0
            yellow = 0
            red = 0
        }
    }
}

function Resolve-AbsolutePath {
    param(
        [string]$BasePath,
        [string]$TargetPath
    )

    if ([System.IO.Path]::IsPathRooted($TargetPath)) {
        return [string](Resolve-Path -LiteralPath $TargetPath)
    }

    return [string](Resolve-Path -LiteralPath (Join-Path -Path $BasePath -ChildPath $TargetPath))
}

function To-RepoRelativePath {
    param(
        [string]$Root,
        [string]$Path
    )

    $rootNormalized = $Root.TrimEnd('\')
    if ($Path.StartsWith($rootNormalized, [System.StringComparison]::OrdinalIgnoreCase)) {
        $relative = $Path.Substring($rootNormalized.Length).TrimStart('\')
    }
    else {
        $relative = $Path
    }

    return ($relative -replace '\\', '/')
}

function Get-DocComplexitySeverity {
    param(
        [int]$PhysicalLoc,
        [int]$LogicalLoc,
        [int]$GreenPhysical,
        [int]$GreenLogical,
        [int]$YellowPhysical,
        [int]$YellowLogical
    )

    if ($PhysicalLoc -gt $YellowPhysical -or $LogicalLoc -gt $YellowLogical) {
        return 'red'
    }

    if ($PhysicalLoc -gt $GreenPhysical -or $LogicalLoc -gt $GreenLogical) {
        return 'yellow'
    }

    return 'green'
}

function Get-DocLogicalLoc {
    param([string[]]$Lines)

    return [int]@(
        $Lines | Where-Object {
            if ([string]::IsNullOrWhiteSpace($_)) {
                return $false
            }

            $trimmed = $_.Trim()
            return -not ($trimmed.StartsWith('#') -or $trimmed.StartsWith('-') -or $trimmed.StartsWith('*'))
        }
    ).Count
}

function Get-ComplexityMetricsSummary {
    param([string]$Root)

    $metrics = [ordered]@{
        agents = [ordered]@{
            total_files = 0
            green = 0
            yellow = 0
            red = 0
        }
        skills = [ordered]@{
            total_files = 0
            green = 0
            yellow = 0
            red = 0
        }
    }

    $scanRoots = @(
        (Join-Path -Path $Root -ChildPath '.github'),
        (Join-Path -Path $Root -ChildPath '.mastermind')
    )

    $agentFiles = New-Object System.Collections.Generic.List[string]
    $skillFiles = New-Object System.Collections.Generic.List[string]

    foreach ($scanRoot in $scanRoots) {
        if (-not (Test-Path -LiteralPath $scanRoot)) {
            continue
        }

        foreach ($filePath in @(Get-ChildItem -LiteralPath $scanRoot -Recurse -File -Filter '*.agent.md' | Select-Object -ExpandProperty FullName)) {
            $agentFiles.Add([string]$filePath) | Out-Null
        }

        foreach ($filePath in @(Get-ChildItem -LiteralPath $scanRoot -Recurse -File -Filter 'SKILL.md' | Select-Object -ExpandProperty FullName)) {
            $skillFiles.Add([string]$filePath) | Out-Null
        }
    }

    $uniqueAgentFiles = @($agentFiles | Sort-Object -Unique)
    $uniqueSkillFiles = @($skillFiles | Sort-Object -Unique)

    foreach ($path in $uniqueAgentFiles) {
        $lines = @(Get-Content -LiteralPath $path -Encoding utf8)
        $physicalLoc = [int]$lines.Count
        $logicalLoc = Get-DocLogicalLoc -Lines $lines
        $severity = Get-DocComplexitySeverity -PhysicalLoc $physicalLoc -LogicalLoc $logicalLoc -GreenPhysical 120 -GreenLogical 75 -YellowPhysical 160 -YellowLogical 110

        $metrics.agents.total_files += 1
        $metrics.agents.$severity += 1
    }

    foreach ($path in $uniqueSkillFiles) {
        $lines = @(Get-Content -LiteralPath $path -Encoding utf8)
        $physicalLoc = [int]$lines.Count
        $logicalLoc = Get-DocLogicalLoc -Lines $lines
        $severity = Get-DocComplexitySeverity -PhysicalLoc $physicalLoc -LogicalLoc $logicalLoc -GreenPhysical 180 -GreenLogical 110 -YellowPhysical 240 -YellowLogical 160

        $metrics.skills.total_files += 1
        $metrics.skills.$severity += 1
    }

    return [PSCustomObject]$metrics
}

try {
    $resolvedRoot = [string](Resolve-Path -LiteralPath $ProjectRoot)
    $resolvedRulesPath = Resolve-AbsolutePath -BasePath $resolvedRoot -TargetPath $RulesPath

    $summary.project_root = $resolvedRoot
    $summary.rules_path = $resolvedRulesPath

    $rulesRaw = Get-Content -LiteralPath $resolvedRulesPath -Raw -Encoding utf8
    $rules = @($rulesRaw | ConvertFrom-Json)

    if ($rules.Count -eq 0) {
        throw 'Anchoring rules file is empty.'
    }

    $skillNames = New-Object System.Collections.Generic.List[string]
    $skillsRoots = @(
        (Join-Path -Path $resolvedRoot -ChildPath '.github/skills'),
        (Join-Path -Path $resolvedRoot -ChildPath '.mastermind/skills')
    )

    foreach ($skillsRoot in $skillsRoots) {
        if (-not (Test-Path -LiteralPath $skillsRoot)) {
            continue
        }

        foreach ($skillName in @(Get-ChildItem -LiteralPath $skillsRoot -Directory | Select-Object -ExpandProperty Name)) {
            if (-not [string]::IsNullOrWhiteSpace($skillName)) {
                $skillNames.Add([string]$skillName) | Out-Null
            }
        }
    }

    $skillNames = @($skillNames | Select-Object -Unique)
    if ($skillNames.Count -eq 0) {
        throw 'No skills found in .github/skills or .mastermind/skills.'
    }

    $agentsRoot = Join-Path -Path $resolvedRoot -ChildPath '.github/agents'
    $allScripts = @(
        Get-ChildItem -LiteralPath $agentsRoot -Recurse -File -Filter '*.ps1'
    )

    $summary.counts.total_scripts = $allScripts.Count

    $missingScripts = @()
    $unknownSkills = @()
    $anchoredScripts = @()

    foreach ($scriptFile in $allScripts) {
        $relativePath = To-RepoRelativePath -Root $resolvedRoot -Path $scriptFile.FullName

        if (-not $IncludeTests -and $relativePath -match '^\.github/agents/tests/') {
            continue
        }

        $summary.counts.evaluated_scripts += 1

        $matchedRule = $null
        foreach ($rule in $rules) {
            if ($relativePath -match [string]$rule.pattern) {
                $matchedRule = $rule
                break
            }
        }

        if ($null -eq $matchedRule) {
            $missingScripts += $relativePath
            continue
        }

        $ruleSkills = @($matchedRule.skills)
        $unknownForScript = @($ruleSkills | Where-Object { $_ -notin $skillNames })
        foreach ($skillName in $unknownForScript) {
            $unknownSkills += [PSCustomObject]@{
                    script_path = $relativePath
                    skill_name = [string]$skillName
                    rule_name = [string]$matchedRule.name
                }
        }

        $anchoredScripts += [PSCustomObject]@{
                script_path = $relativePath
                pipeline_stage = [string]$matchedRule.pipeline_stage
                skills = @($ruleSkills)
                rule_name = [string]$matchedRule.name
            }

        $summary.counts.matched_scripts += 1
    }

    $summary.missing_scripts = @($missingScripts | Sort-Object -Unique)
    $summary.unknown_skill_references = @($unknownSkills | Sort-Object -Property script_path, skill_name)
    $summary.anchored_scripts = @($anchoredScripts | Sort-Object -Property script_path)

    $summary.counts.missing_scripts = $summary.missing_scripts.Count
    $summary.counts.unknown_skill_references = $summary.unknown_skill_references.Count
    $policyViolations = @()

    $duplicateOrchestratorPath = '.mastermind/agents/domain-orchestrator.agent.md'
    $duplicateOrchestratorFullPath = Join-Path -Path $resolvedRoot -ChildPath $duplicateOrchestratorPath
    if (Test-Path -LiteralPath $duplicateOrchestratorFullPath) {
        $policyViolations += [PSCustomObject]@{
            code = 'R2'
            message = 'Duplicate orchestrator detected in additional agents path.'
            path = $duplicateOrchestratorPath
        }
    }

    $orchestratorExtensionSkillPath = '.mastermind/skills/orchestrator-extensions/SKILL.md'
    $orchestratorExtensionSkillFullPath = Join-Path -Path $resolvedRoot -ChildPath $orchestratorExtensionSkillPath
    if (-not (Test-Path -LiteralPath $orchestratorExtensionSkillFullPath)) {
        $policyViolations += [PSCustomObject]@{
            code = 'extension'
            message = 'Missing required orchestrator extension skill file.'
            path = $orchestratorExtensionSkillPath
        }
    }

    $summary.policy_violations = @($policyViolations | Sort-Object -Property code, path)
    $summary.counts.policy_violations = $summary.policy_violations.Count
    $summary.complexity_metrics = Get-ComplexityMetricsSummary -Root $resolvedRoot

    if (
        $summary.counts.missing_scripts -eq 0 -and
        $summary.counts.unknown_skill_references -eq 0 -and
        $summary.counts.policy_violations -eq 0
    ) {
        $summary.status = 'pass'
        $summary.succeeded = $true
        $summary.message = 'All scripts are anchored to pipeline stage and skills.'
    }
    else {
        $violationGroups = [System.Collections.Generic.List[string]]::new()
        if ($summary.counts.missing_scripts -gt 0)         { $violationGroups.Add('missing_scripts') }
        if ($summary.counts.unknown_skill_references -gt 0) { $violationGroups.Add('unknown_skill_references') }
        if ($summary.counts.policy_violations -gt 0)        { $violationGroups.Add('policy_violations') }
        $summary.status = 'fail'
        $summary.succeeded = $false
        $summary.message = "Validation failed: $($violationGroups -join ', ')."
    }
}
catch {
    $summary.status = 'fail'
    $summary.succeeded = $false
    $summary.message = 'Script anchoring validation failed.'
    $summary.error_type = $_.Exception.GetType().FullName
    $summary.error_message = $_.Exception.Message
}
finally {
    $summary.duration_ms = [int][Math]::Round(((Get-Date) - $startedAt).TotalMilliseconds)
    $summaryObject = [PSCustomObject]$summary

    if ($EmitJson) {
        $summaryObject | ConvertTo-Json -Depth 12 | Write-Output
    }
    else {
        $summaryObject | ConvertTo-Json -Depth 12 | Write-Output
    }

    if ($FailOnMissing -and -not $summaryObject.succeeded) {
        exit 1
    }
}
