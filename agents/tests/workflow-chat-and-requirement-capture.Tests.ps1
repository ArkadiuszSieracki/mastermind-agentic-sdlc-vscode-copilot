Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'workflow chat and requirement capture loggers' {
    BeforeAll {
        $chatScriptPath = Join-Path $PSScriptRoot '..\log-workflow-chat-turn.ps1'
        $requirementScriptPath = Join-Path $PSScriptRoot '..\log-requirement-capture.ps1'
        $artifactConfigSource = Join-Path $PSScriptRoot '..\..\..\.mastermind\config\artifact-paths.json'
    }

    It 'log-workflow-chat-turn zapisuje accepted i event_type gdy podane' {
        Push-Location $TestDrive
        try {
            $chatPath = '.mastermind\workflow-chat-log.jsonl'
            & $chatScriptPath -IterationId 'it-chat-1' -Domain 'general' -Role 'user' -Message 'Czy to zaakceptowane?' -ChatLogPath $chatPath -EventType 'requirement_capture' -Accepted $true | Out-Null

            $lines = @(Get-Content -Path $chatPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            $lines.Count | Should -Be 1
            $entry = $lines[0] | ConvertFrom-Json

            [string]$entry.iteration_id | Should -Be 'it-chat-1'
            [bool]$entry.accepted | Should -Be $true
            [string]$entry.event_type | Should -Be 'requirement_capture'
        }
        finally {
            Pop-Location
        }
    }

    It 'log-workflow-chat-turn pozostaje kompatybilny bez EventType i Accepted' {
        Push-Location $TestDrive
        try {
            $chatPath = '.mastermind\workflow-chat-log.jsonl'
            & $chatScriptPath -IterationId 'it-chat-2' -Domain 'general' -Role 'assistant' -Message 'stara skladnia' -ChatLogPath $chatPath | Out-Null

            $lines = @(Get-Content -Path $chatPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            $entry = $lines[$lines.Count - 1] | ConvertFrom-Json

            [bool]$entry.accepted | Should -Be $false
            $hasEventType = $null -ne $entry.PSObject.Properties['event_type']
            $hasEventType | Should -Be $false
        }
        finally {
            Pop-Location
        }
    }

    It 'log-requirement-capture zapisuje wpis i fallback normalized_prompt' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.mastermind\config' -Force | Out-Null
            Copy-Item -Path $artifactConfigSource -Destination '.mastermind\config\artifact-paths.json' -Force

            & $requirementScriptPath -IterationId 'it-req-1' -Domain 'wizard' -PromptText 'Dodaj filtr po dacie' | Out-Null

            $logPath = '.mastermind\requirement-capture.jsonl'
            Test-Path $logPath | Should -Be $true

            $lines = @(Get-Content -Path $logPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            $lines.Count | Should -Be 1
            $entry = $lines[0] | ConvertFrom-Json

            [string]$entry.type | Should -Be 'requirement_capture'
            [string]$entry.iteration_id | Should -Be 'it-req-1'
            [string]$entry.domain | Should -Be 'wizard'
            [string]$entry.prompt_text | Should -Be 'Dodaj filtr po dacie'
            [string]$entry.normalized_prompt | Should -Be 'Dodaj filtr po dacie'
            [string]$entry.acceptance_marker | Should -Be 'accepted'
        }
        finally {
            Pop-Location
        }
    }
}
