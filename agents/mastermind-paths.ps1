Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-MastermindCustomizationRoots {
    param(
        [string]$ResolvedRoot,
        [string]$ConfigRelativePath = '.mastermind/agent-paths.json'
    )

    $defaultSkillRoots = @('.github/skills')
    $defaultAgentRoots = @('.github/agents')

    $configPath = Join-Path $ResolvedRoot $ConfigRelativePath
    if (-not (Test-Path -LiteralPath $configPath)) {
        return [PSCustomObject]@{
            skill_roots = @($defaultSkillRoots)
            agent_roots = @($defaultAgentRoots)
            config_found = $false
        }
    }

    $raw = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8
    $config = $raw | ConvertFrom-Json

    $skillRoots = New-Object System.Collections.Generic.List[string]
    $agentRoots = New-Object System.Collections.Generic.List[string]

    foreach ($path in @($defaultSkillRoots + @($config.skills.additional_roots))) {
        if (-not [string]::IsNullOrWhiteSpace($path)) {
            $skillRoots.Add([string]$path) | Out-Null
        }
    }

    foreach ($path in @($defaultAgentRoots + @($config.agents.additional_roots))) {
        if (-not [string]::IsNullOrWhiteSpace($path)) {
            $agentRoots.Add([string]$path) | Out-Null
        }
    }

    return [PSCustomObject]@{
        skill_roots = @($skillRoots | Select-Object -Unique)
        agent_roots = @($agentRoots | Select-Object -Unique)
        config_found = $true
    }
}