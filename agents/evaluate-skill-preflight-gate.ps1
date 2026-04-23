param(
    [string]$IterationId,
    [string]$Date = (Get-Date -Format 'yyyy-MM-dd'),
    [string]$Domain = 'general',
    [string]$MainFrictionDriver = 'unknown',
    [string]$NextImprovement = 'tbd',
    [int]$ReworkLoops = 0,
    [int]$FailedValidations = 0,
    [int]$BlockedTasks = 0,
    [int]$SkillsRejectedTotal = 0,
    [int]$PreflightChecksPassed = 0,
    [int]$PreflightChecksTotal = 0,
    [string]$SummaryLogPath = '',
    [string]$LogPath = '',
    [int]$LookbackIterations = 6,
    [int]$MinFrictionOccurrencesForSkill = 2,
    [int]$MinValidationFailuresForPreflight = 1,
    [string[]]$TouchedPaths = @(),
    [string]$SkillsUsageMap = 'NA',
    [string[]]$RequiredPowerShellSkills = @('powershell-executor', 'powershell-strict-mode'),
    [switch]$EmitJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'get-artifact-paths.ps1')
if (-not $SummaryLogPath -or -not $LogPath) {
    $_ap = Get-ArtifactPaths -ProjectRoot (Resolve-Path (Join-Path $PSScriptRoot '../..'))
    if (-not $SummaryLogPath) { $SummaryLogPath = $_ap.SummaryLog }
    if (-not $LogPath) { $LogPath = $_ap.SkillPreflightLog }
}

if ([string]::IsNullOrWhiteSpace($IterationId)) { throw 'IterationId is required and must not be empty.' }

function Normalize-Slug {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return 'unknown'
    }

    return (($Value.ToLowerInvariant() -replace '[^a-z0-9]+', '-') -replace '(^-+)|(-+$)', '')
}

function Append-CsvRecord {
    param(
        [string]$Path,
        [string[]]$CsvLines
    )

    $dir = Split-Path -Path $Path -Parent
    if (-not [string]::IsNullOrWhiteSpace($dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    $currentRows = @($CsvLines | ConvertFrom-Csv)
    if ($currentRows.Count -le 0) {
        return
    }

    $incomingHeaderColumns = @(([string]$CsvLines[0]).Split(',') | ForEach-Object { $_.Trim().Trim('"') })
    $incomingHeaderLine = $incomingHeaderColumns -join ','
    $incomingDataLines = @($CsvLines | Select-Object -Skip 1)

    if (-not (Test-Path -Path $Path)) {
        Set-Content -Path $Path -Value @($incomingHeaderLine) -Encoding UTF8
        if ($incomingDataLines.Count -gt 0) {
            Add-Content -Path $Path -Value $incomingDataLines -Encoding UTF8
        }
        return
    }

    $existingLines = @(Get-Content -Path $Path -Encoding UTF8)
    if ($existingLines.Count -le 0) {
        Set-Content -Path $Path -Value @($incomingHeaderLine) -Encoding UTF8
        if ($incomingDataLines.Count -gt 0) {
            Add-Content -Path $Path -Value $incomingDataLines -Encoding UTF8
        }
        return
    }

    $headerColumns = @(([string]$existingLines[0]).Split(',') | ForEach-Object { $_.Trim().Trim('"') })

    $existingRows = @()
    try {
        $existingRows = @(Import-Csv -Path $Path)
    }
    catch {
        $existingRows = @()
    }

    $rowsToAppend = New-Object System.Collections.Generic.List[object]
    foreach ($currentRow in @($currentRows)) {
        $currentIterationId = ''
        if ($null -ne $currentRow.PSObject.Properties['iteration_id']) {
            $currentIterationId = [string]$currentRow.iteration_id
        }

        if (-not [string]::IsNullOrWhiteSpace($currentIterationId) -and $existingRows.Count -gt 0) {
            $alreadyExists = @($existingRows | Where-Object {
                    $existingIterationId = if ($null -ne $_.PSObject.Properties['iteration_id']) { [string]$_.iteration_id } else { '' }
                    $existingIterationId -eq $currentIterationId
                })
            if ($alreadyExists.Count -gt 0) {
                continue
            }
        }

        $alignedRow = [ordered]@{}
        foreach ($column in $headerColumns) {
            if ($null -ne $currentRow.PSObject.Properties[$column]) {
                $alignedRow[$column] = [string]$currentRow.PSObject.Properties[$column].Value
            }
            else {
                $alignedRow[$column] = ''
            }
        }

        $rowsToAppend.Add([PSCustomObject]$alignedRow)
    }

    if ($rowsToAppend.Count -le 0) {
        return
    }

    $appendLines = @($rowsToAppend.ToArray() | ConvertTo-Csv -NoTypeInformation | Select-Object -Skip 1)
    if ($appendLines.Count -gt 0) {
        Add-Content -Path $Path -Value $appendLines -Encoding UTF8
    }
}

function Parse-SkillsUsageMap {
    param([string]$Map)

    $parsedSkills = @{}
    if ([string]::IsNullOrWhiteSpace($Map) -or [string]$Map -eq 'NA') {
        return $parsedSkills
    }

    foreach ($entry in @(([string]$Map) -split '\|')) {
        if ([string]::IsNullOrWhiteSpace($entry)) {
            continue
        }

        $parts = @($entry -split ':', 2)
        if ($parts.Count -lt 2) {
            continue
        }

        $skillName = [string]$parts[0]
        if ([string]::IsNullOrWhiteSpace($skillName)) {
            continue
        }

        $parsedSkills[$skillName.Trim()] = $true
    }

    return $parsedSkills
}

$mainFriction = if ([string]::IsNullOrWhiteSpace($MainFrictionDriver)) { 'unknown' } else { $MainFrictionDriver.Trim().ToLowerInvariant() }
$domainNormalized = Normalize-Slug -Value $Domain
$frictionNormalized = Normalize-Slug -Value $mainFriction
$isUnknownFriction = @('unknown', 'none') -contains $mainFriction

$recentRows = @()
if (Test-Path $SummaryLogPath) {
    $allRows = @(Import-Csv -Path $SummaryLogPath)
    $domainRows = @($allRows | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_.domain) -and
            [string]$_.domain -eq $Domain
        })

    $domainRowsCount = @($domainRows).Count
    $skip = [Math]::Max($domainRowsCount - $LookbackIterations, 0)
    if ($skip -gt 0) {
        $recentRows = @($domainRows | Select-Object -Skip $skip)
    }
    else {
        $recentRows = @($domainRows)
    }
}

$frictionOccurrences = 0
if (-not $isUnknownFriction) {
    $frictionOccurrences = @($recentRows | Where-Object {
            $rowDriver = if ([string]::IsNullOrWhiteSpace([string]$_.main_friction_driver)) { 'unknown' } else { [string]$_.main_friction_driver }
            $rowDriver.Trim().ToLowerInvariant() -eq $mainFriction
        }).Count
}

$recommendSkill = (-not $isUnknownFriction) -and ($frictionOccurrences -ge $MinFrictionOccurrencesForSkill)
$preflightFailedSignal = $FailedValidations -ge $MinValidationFailuresForPreflight
$preflightRateSignal = ($PreflightChecksTotal -gt 0) -and ($PreflightChecksPassed -lt $PreflightChecksTotal)
$recommendPreflight = $preflightFailedSignal -or $preflightRateSignal

$signalCount = 0
if ($recommendSkill) { $signalCount += 1 }
if ($preflightFailedSignal) { $signalCount += 1 }
if ($preflightRateSignal) { $signalCount += 1 }

$confidence = if ($signalCount -ge 3) {
    'high'
}
elseif ($signalCount -ge 1) {
    'medium'
}
else {
    'low'
}

$nextAction = 'none'
if ($recommendSkill -and $recommendPreflight) {
    $nextAction = 'create-both'
}
elseif ($recommendSkill) {
    $nextAction = 'create-skill'
}
elseif ($recommendPreflight) {
    $nextAction = 'create-preflight-script'
}

$gateStatus = if ($recommendSkill -or $recommendPreflight) { 'warn' } else { 'pass' }
$suggestedSkillId = "$domainNormalized-$frictionNormalized"
$suggestedPreflightScript = ".github/agents/preflight/preflight-$suggestedSkillId.ps1"

$hasPsTouched = $false
foreach ($touchedPath in @($TouchedPaths)) {
    if ($null -eq $touchedPath) {
        continue
    }

    $pathValue = [string]$touchedPath
    if ([string]::IsNullOrWhiteSpace($pathValue)) {
        continue
    }

    if ($pathValue.EndsWith('.ps1', [System.StringComparison]::OrdinalIgnoreCase)) {
        $hasPsTouched = $true
        break
    }
}

$requiredPowerShellSkillsList = @($RequiredPowerShellSkills | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { ([string]$_).Trim() })
$skillsUsageLookup = Parse-SkillsUsageMap -Map $SkillsUsageMap
$missingRequiredSkills = New-Object System.Collections.Generic.List[string]

if ($hasPsTouched) {
    foreach ($requiredSkill in @($requiredPowerShellSkillsList)) {
        if (-not $skillsUsageLookup.ContainsKey($requiredSkill)) {
            $missingRequiredSkills.Add($requiredSkill)
        }
    }
}

$powershellGuardPassed = (-not $hasPsTouched) -or ($missingRequiredSkills.Count -eq 0)

if ($hasPsTouched -and -not $powershellGuardPassed) {
    $gateStatus = 'warn'
    if ([string]$nextAction -eq 'none') {
        $nextAction = 'enforce-existing-skill'
    }
    $recommendSkill = $true
    if ([string]$confidence -eq 'low') {
        $confidence = 'medium'
    }
}

$requiredSkillsJoined = if ($requiredPowerShellSkillsList.Count -gt 0) { $requiredPowerShellSkillsList -join '|' } else { 'none' }
$missingRequiredSkillsJoined = if ($missingRequiredSkills.Count -gt 0) { @($missingRequiredSkills.ToArray()) -join '|' } else { 'none' }

$result = [PSCustomObject][ordered]@{
    date = $Date
    iteration_id = $IterationId
    domain = $Domain
    main_friction_driver = $MainFrictionDriver
    next_improvement = $NextImprovement
    friction_occurrences = $frictionOccurrences
    recommend_skill = $recommendSkill
    recommend_preflight = $recommendPreflight
    confidence = $confidence
    gate_status = $gateStatus
    powershell_guard_required = $hasPsTouched
    powershell_guard_passed = $powershellGuardPassed
    powershell_required_skills = $requiredSkillsJoined
    powershell_missing_required_skills = $missingRequiredSkillsJoined
    next_action = $nextAction
    suggested_skill_id = $suggestedSkillId
    suggested_preflight_script = $suggestedPreflightScript
    rework_loops = $ReworkLoops
    failed_validations = $FailedValidations
    blocked_tasks = $BlockedTasks
    skills_rejected_total = $SkillsRejectedTotal
    preflight_checks_passed = $PreflightChecksPassed
    preflight_checks_total = $PreflightChecksTotal
}

$csvLines = $result | ConvertTo-Csv -NoTypeInformation
Append-CsvRecord -Path $LogPath -CsvLines $csvLines

if ($EmitJson) {
    $result | ConvertTo-Json -Depth 4
}
