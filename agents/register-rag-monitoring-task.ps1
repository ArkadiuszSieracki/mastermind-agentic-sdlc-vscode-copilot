param(
    [string]$ProjectRoot = '.',
    [string]$TaskName = 'Martous-RAG-Monitoring',
    [string]$At = '09:00',
    [int]$RepeatHours = 24,
    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'get-artifact-paths.ps1')

function ConvertTo-TimeSpanFromClock {
    param([string]$ClockText)

    [TimeSpan]$clock = [TimeSpan]::Zero
    if (-not [TimeSpan]::TryParseExact($ClockText, 'hh\:mm', [System.Globalization.CultureInfo]::InvariantCulture, [ref]$clock)) {
        throw 'Parameter At must be in HH:mm format, for example 09:00.'
    }
    return $clock
}

if ($RepeatHours -lt 1) {
    throw 'RepeatHours must be at least 1.'
}

$resolvedRoot = (Resolve-Path -Path $ProjectRoot).Path
$scriptPath = Join-Path -Path $resolvedRoot -ChildPath '.github/agents/record-rag-trend-snapshot.ps1'
if (-not (Test-Path -Path $scriptPath)) {
    throw ('Missing script: ' + $scriptPath)
}

$pwshCommand = Get-Command -Name 'pwsh' -ErrorAction SilentlyContinue
if ($null -eq $pwshCommand) {
    throw 'pwsh executable not found in PATH.'
}

$_paths = Get-ArtifactPaths -ProjectRoot $resolvedRoot
$historyPath = $_paths['rag_trend_history']
$actionArgs = '-NoProfile -ExecutionPolicy Bypass -File "' + $scriptPath + '" -ProjectRoot "' + $resolvedRoot + '" -HistoryPath "' + $historyPath + '"'
$action = New-ScheduledTaskAction -Execute $pwshCommand.Source -Argument $actionArgs

$timeOfDay = ConvertTo-TimeSpanFromClock -ClockText $At
$startAt = [datetime]::Today.Add($timeOfDay)
$repeatInterval = New-TimeSpan -Hours $RepeatHours
$repeatDuration = New-TimeSpan -Days 3650
$trigger = New-ScheduledTaskTrigger -Once -At $startAt -RepetitionInterval $repeatInterval -RepetitionDuration $repeatDuration

$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries

$existingTask = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if ($null -ne $existingTask -and -not $Force) {
    throw ('Task already exists: ' + $TaskName + '. Use -Force to overwrite it.')
}

if ($null -ne $existingTask -and $Force) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
}

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Description 'Automatic RAG trend snapshot monitoring.' | Out-Null

$finalTask = Get-ScheduledTask -TaskName $TaskName
$finalTrigger = @($finalTask.Triggers | Select-Object -First 1)
$startBoundary = if ($finalTrigger.Count -gt 0) { [string]$finalTrigger[0].StartBoundary } else { [string]$startAt }
$interval = if ($finalTrigger.Count -gt 0 -and $null -ne $finalTrigger[0].Repetition) { [string]$finalTrigger[0].Repetition.Interval } else { ('PT' + [string]$RepeatHours + 'H') }

Write-Output ('Task registered: ' + $TaskName)
Write-Output ('Action: ' + $pwshCommand.Source + ' ' + $actionArgs)
Write-Output ('Trigger: start=' + $startBoundary + ' repeat_interval=' + $interval)
Write-Output 'Next: analyze trends with:'
Write-Output 'pwsh -NoProfile -ExecutionPolicy Bypass -File .github/agents/report-rag-trend-history.ps1 -ProjectRoot . -LastN 30 -CompareRowsBack 7'
