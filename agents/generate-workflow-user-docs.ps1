param(
    [string]$IterationId,
    [string]$Date = (Get-Date -Format 'yyyy-MM-dd'),
    [string]$Domain = 'general',
    [string]$SummaryLogPath = '',
    [string]$MetricsLogPath = '',
    [string]$OutputDir = '',
    [switch]$EmitJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'get-artifact-paths.ps1')
if (-not $SummaryLogPath -or -not $MetricsLogPath) {
    $_ap = Get-ArtifactPaths -ProjectRoot (Resolve-Path (Join-Path $PSScriptRoot '../..'))
    if (-not $SummaryLogPath) { $SummaryLogPath = $_ap.SummaryLog }
    if (-not $MetricsLogPath) { $MetricsLogPath = $_ap.MetricsLog }
}
if (-not $OutputDir) {
    if (-not $_ap) { $_ap = Get-ArtifactPaths -ProjectRoot (Resolve-Path (Join-Path $PSScriptRoot '../..')) }
    $OutputDir = $_ap['docs_root']
}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $scriptDir 'workflow-user-docs-core.ps1')

$result = Invoke-WorkflowUserDocsGeneration -IterationId $IterationId -Date $Date -Domain $Domain -SummaryLogPath $SummaryLogPath -MetricsLogPath $MetricsLogPath -OutputDir $OutputDir

if ($EmitJson) {
    $result | ConvertTo-Json -Depth 4
}
else {
    Write-Output "Generated PL iteration index: $($result.iteration_index_pl)"
    Write-Output "Generated EN iteration index: $($result.iteration_index_en)"
    Write-Output "Generated PL user guide: $($result.user_guide_pl)"
    Write-Output "Generated EN user guide: $($result.user_guide_en)"
}
