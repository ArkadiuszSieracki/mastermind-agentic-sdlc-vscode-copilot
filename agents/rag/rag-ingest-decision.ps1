param(
    [string]$ProjectRoot = '.',
    [string]$DecisionsDir = '.mastermind/decisions',
    [string]$Id,
    [string]$Title,
    [string]$Summary = '',
    [string]$Domain = 'general',
    [string]$Status = 'accepted',
    [string]$Date = (Get-Date -Format 'yyyy-MM-dd'),
    [string]$Category = '',
    [string]$ChangedBy = '',
    [string]$ChangeReason = '',
    [string]$Revision = '',
    [string[]]$Tags = @(),
    [string[]]$Files = @(),
    [string[]]$Features = @(),
    [string[]]$TechFeatures = @(),
    [string[]]$UserStories = @(),
    [string[]]$Supersedes = @(),
    [string[]]$DependsOn = @(),
    [string[]]$AlternativeTo = @(),
    [bool]$AppendRevision = $true,
    [bool]$RefreshRag = $true,
    [string]$RagBuildScriptPath = '.github/agents/build-rag-graph.ps1',
    [string]$RagOutputDir = '.mastermind',
    [switch]$EmitJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($Id)) {
    throw 'Id is required.'
}

if ([string]::IsNullOrWhiteSpace($Title)) {
    throw 'Title is required.'
}

$safeId = ($Id.ToLowerInvariant() -replace '[^a-z0-9\-_]+', '-') -replace '-{2,}', '-'
$safeId = $safeId.Trim('-')
if ([string]::IsNullOrWhiteSpace($safeId)) {
    throw 'Id must contain alphanumeric characters.'
}

$resolvedRoot = (Resolve-Path $ProjectRoot).Path
$resolvedDecisions = if ([System.IO.Path]::IsPathRooted($DecisionsDir)) {
    $DecisionsDir
}
else {
    Join-Path $resolvedRoot $DecisionsDir
}

if (-not (Test-Path $resolvedDecisions)) {
    New-Item -ItemType Directory -Path $resolvedDecisions -Force | Out-Null
}

$decisionPath = Join-Path $resolvedDecisions "$safeId.json"

$existingDecision = $null
if (Test-Path -Path $decisionPath) {
    try {
        $existingDecision = Get-Content -Path $decisionPath -Raw | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        $existingDecision = $null
    }
}

$resolvedCategory = if ([string]::IsNullOrWhiteSpace($Category)) { $Domain } else { $Category.Trim() }
if ([string]::IsNullOrWhiteSpace($resolvedCategory)) {
    $resolvedCategory = 'general'
}

$resolvedRevision = $Revision.Trim()
if ([string]::IsNullOrWhiteSpace($resolvedRevision)) {
    $nextRevisionNumber = 1
    if ($null -ne $existingDecision -and $null -ne $existingDecision.PSObject.Properties['revisions']) {
        $nextRevisionNumber = @($existingDecision.revisions).Count + 1
    }
    $resolvedRevision = "v$nextRevisionNumber"
}

$revisionEntry = [PSCustomObject][ordered]@{
    revision = $resolvedRevision
    changed_at = (Get-Date).ToString('o')
    changed_by = if ([string]::IsNullOrWhiteSpace($ChangedBy)) { 'unknown' } else { $ChangedBy.Trim() }
    reason = if ([string]::IsNullOrWhiteSpace($ChangeReason)) { 'update' } else { $ChangeReason.Trim() }
    status = $Status
    summary = $Summary
}

$revisions = New-Object System.Collections.Generic.List[object]
if ($null -ne $existingDecision -and $null -ne $existingDecision.PSObject.Properties['revisions']) {
    foreach ($existingRevision in @($existingDecision.revisions)) {
        $revisions.Add($existingRevision) | Out-Null
    }
}

if ($AppendRevision) {
    $revisions.Add($revisionEntry) | Out-Null
}
elseif ($revisions.Count -eq 0) {
    $revisions.Add($revisionEntry) | Out-Null
}

$decision = [PSCustomObject][ordered]@{
    id = $safeId
    title = $Title
    summary = $Summary
    domain = $Domain
    category = $resolvedCategory
    status = $Status
    date = $Date
    tags = @($Tags | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    files = @($Files | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    features = @($Features | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    tech_features = @($TechFeatures | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    user_stories = @($UserStories | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    supersedes = @($Supersedes | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    depends_on = @($DependsOn | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    alternative_to = @($AlternativeTo | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    revisions = $revisions.ToArray()
}

$decision | ConvertTo-Json -Depth 5 | Set-Content -Path $decisionPath -Encoding UTF8

$graphRefresh = 'SKIP'
if ($RefreshRag) {
    if (-not (Test-Path $RagBuildScriptPath)) {
        throw "RAG refresh requested but script not found: $RagBuildScriptPath"
    }

    $changedPath = $decisionPath.Replace($resolvedRoot, '').TrimStart([char[]]@('\', '/')).Replace('\', '/')
    & $RagBuildScriptPath -ProjectRoot $resolvedRoot -OutputDir $RagOutputDir -Incremental -ChangedPaths @($changedPath) | Out-Null
    $graphRefresh = 'PASS'
}

$result = [PSCustomObject]@{
    decision_id = $safeId
    file = $decisionPath.Replace('\\', '/')
    refresh_rag = $graphRefresh
}

if ($EmitJson) {
    $result | ConvertTo-Json -Depth 4
}
else {
    Write-Output "Decision saved: $safeId"
    Write-Output "File: $($result.file)"
    Write-Output "RAG refresh: $graphRefresh"
}