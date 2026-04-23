param(
    [string]$IterationId,
    [string]$Domain = 'general',
    [string]$PromptText,
    [string]$NormalizedPrompt = '',
    [string]$AcceptanceMarker = 'accepted',
    [string]$RequirementLogPath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($IterationId)) { throw 'IterationId is required.' }
if ([string]::IsNullOrWhiteSpace($PromptText)) { throw 'PromptText is required.' }

. (Join-Path $PSScriptRoot 'get-artifact-paths.ps1')

$resolvedRoot = (Resolve-Path '.').Path
$resolvedRequirementLog = $RequirementLogPath
if ([string]::IsNullOrWhiteSpace($resolvedRequirementLog)) {
    $projectRoot = $resolvedRoot
    if (-not (Test-Path -Path (Join-Path $projectRoot '.mastermind/config/artifact-paths.json'))) {
        $projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
    }

    $artifactPaths = Get-ArtifactPaths -ProjectRoot $projectRoot
    $resolvedRequirementLog = [string]$artifactPaths['requirement_capture_log']
}
elseif (-not [System.IO.Path]::IsPathRooted($resolvedRequirementLog)) {
    $resolvedRequirementLog = Join-Path $resolvedRoot $resolvedRequirementLog
}

$requirementDir = Split-Path -Path $resolvedRequirementLog -Parent
if (-not [string]::IsNullOrWhiteSpace($requirementDir)) {
    New-Item -ItemType Directory -Path $requirementDir -Force | Out-Null
}

$effectiveNormalizedPrompt = if ([string]::IsNullOrWhiteSpace($NormalizedPrompt)) {
    $PromptText
}
else {
    $NormalizedPrompt
}

$entry = [PSCustomObject]@{
    timestamp = (Get-Date).ToString('s')
    iteration_id = $IterationId
    domain = $Domain
    prompt_text = $PromptText
    normalized_prompt = $effectiveNormalizedPrompt
    acceptance_marker = $AcceptanceMarker
    type = 'requirement_capture'
}

Add-Content -Path $resolvedRequirementLog -Value ($entry | ConvertTo-Json -Compress) -Encoding UTF8
Write-Output "Requirement capture logged: iteration=$IterationId domain=$Domain"
