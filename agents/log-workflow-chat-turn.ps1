param(
    [string]$IterationId,
    [string]$Domain = 'general',
    [ValidateSet('user', 'assistant', 'system', 'tool')]
    [string]$Role,
    [string]$Message,
    [string]$Timestamp = (Get-Date).ToString('s'),
    [string]$ChatLogPath = '.mastermind/workflow-chat-log.jsonl',
    [string]$EventType = '',
    [bool]$Accepted = $false
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($IterationId)) { throw 'IterationId is required.' }
if ([string]::IsNullOrWhiteSpace($Role)) { throw 'Role is required.' }
if ([string]::IsNullOrWhiteSpace($Message)) { throw 'Message is required.' }

$resolvedRoot = (Resolve-Path '.').Path
$resolvedChatLog = if ([System.IO.Path]::IsPathRooted($ChatLogPath)) { $ChatLogPath } else { Join-Path $resolvedRoot $ChatLogPath }
$chatDir = Split-Path -Path $resolvedChatLog -Parent
if (-not [string]::IsNullOrWhiteSpace($chatDir)) {
    New-Item -ItemType Directory -Path $chatDir -Force | Out-Null
}

$nextTurnIndex = 1
if (Test-Path $resolvedChatLog) {
    $existing = @(Get-Content -Path $resolvedChatLog | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object {
            try { $_ | ConvertFrom-Json } catch { $null }
        } | Where-Object { $null -ne $_ -and [string]$_.iteration_id -eq $IterationId })
    if ($existing.Count -gt 0) {
        $maxTurn = ($existing | ForEach-Object { [int]$_.turn_index } | Measure-Object -Maximum).Maximum
        $nextTurnIndex = [int]$maxTurn + 1
    }
}

$entry = [PSCustomObject]@{
    timestamp = $Timestamp
    iteration_id = $IterationId
    domain = $Domain
    role = $Role
    turn_index = $nextTurnIndex
    message = $Message
    accepted = [bool]$Accepted
}

if (-not [string]::IsNullOrWhiteSpace($EventType)) {
    Add-Member -InputObject $entry -MemberType NoteProperty -Name 'event_type' -Value $EventType
}

Add-Content -Path $resolvedChatLog -Value ($entry | ConvertTo-Json -Compress) -Encoding UTF8
Write-Output "Chat turn logged: iteration=$IterationId turn=$nextTurnIndex role=$Role"
