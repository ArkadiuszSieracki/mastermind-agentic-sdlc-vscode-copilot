#Requires -Version 5.1

param(
    [string]$ProjectRoot = '.',
    [string]$AgentName = '',
    [string]$Language = 'en',
    [string]$Domain = 'general',
    [ValidateSet('reviewer', 'expert', 'groomer', 'orchestrator')]
    [string]$AgentType = 'expert',
    [scriptblock]$ContentProvider = $null
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

<#
.SYNOPSIS
Generates project-specific agent files during bootstrap.

.DESCRIPTION
Fills agent.template.md with localized content and writes to .mastermind/agents/.
Supports multiple languages and custom agent types.
Environment-aware: adapts to PowerShell version and available tools.
#>

.PARAMETER ProjectRoot
Target project root. Default: current directory.

.PARAMETER AgentName
Name of the agent to generate (e.g., 'domain-expert', 'code-reviewer').

.PARAMETER Language
Target language code (e.g., 'en', 'pl'). Default: 'en'.

.PARAMETER Domain
Domain tag for the agent (e.g., 'backend', 'frontend', 'testing').

.PARAMETER AgentType
Agent type: 'reviewer', 'expert', 'groomer', 'orchestrator'. Default: 'expert'.

.PARAMETER ContentProvider
Script block that returns localized agent content.

.EXAMPLE
  .\generate-agent.ps1 -AgentName 'domain-expert' -Language 'pl' -Domain 'backend' -AgentType 'expert'
#>

param(
    [string]$ProjectRoot = '.',
    [string]$AgentName = '',
    [string]$Language = 'en',
    [string]$Domain = 'general',
    [ValidateSet('reviewer', 'expert', 'groomer', 'orchestrator')]
    [string]$AgentType = 'expert',
    [scriptblock]$ContentProvider = $null
)

function Get-LocalizedAgentContent {
    param(
        [string]$AgentName,
        [string]$Language,
        [string]$Domain,
        [string]$AgentType
    )
    
    # Fallback generic skeleton
    $generic = @{
        AGENT_DESCRIPTION_LOCALIZED = "Agent: $AgentName (type: $AgentType, domain: $Domain, language: $Language)"
        AGENT_RESPONSIBILITIES_LOCALIZED = "Responsibilities for this agent in $Domain domain."
        AGENT_INVOCATION_HELP_LOCALIZED = "Invoke this agent when working on $Domain-related tasks."
        AGENT_CONFIG_HELP_LOCALIZED = "Configuration options for this agent are in .mastermind/standards.json"
        AGENT_CONSTRAINTS_LOCALIZED = "This agent operates within project standards."
    }
    
    return $generic
}

function Invoke-GenerateAgent {
    param(
        [string]$ProjectRoot,
        [string]$AgentName,
        [string]$Language,
        [string]$Domain,
        [string]$AgentType,
        [scriptblock]$ContentProvider
    )
    
    if ([string]::IsNullOrWhitespace($AgentName)) {
        throw "AgentName parameter is required"
    }
    
    $ResolvedRoot = (Resolve-Path -Path $ProjectRoot -ErrorAction Stop).Path
    $TemplateDir = Join-Path $ResolvedRoot '.github/agents/bootstrap-templates'
    $TemplateFile = Join-Path $TemplateDir 'agent.template.md'
    
    if (-not (Test-Path $TemplateFile)) {
        throw "Template not found: $TemplateFile"
    }
    
    # Read template with encoding
    $templateContent = Get-Content -Path $TemplateFile -Raw -Encoding UTF8 -ErrorAction Stop
    if ([string]::IsNullOrWhitespace($templateContent)) {
        throw "Template is empty: $TemplateFile"
    }
    
    # Get localized content
    if ($null -ne $ContentProvider) {
        $content = & $ContentProvider -AgentName $AgentName -Language $Language -Domain $Domain -AgentType $AgentType
    }
    else {
        $content = Get-LocalizedAgentContent -AgentName $AgentName -Language $Language -Domain $Domain -AgentType $AgentType
    }
    
    if ($null -eq $content) {
        throw "ContentProvider returned null for agent $AgentName"
    }
    
    # Apply substitutions (strict mode @() wrapper)
    $generated = $templateContent
    $generated = $generated -replace '\$\{AGENT_NAME\}', $AgentName
    $generated = $generated -replace '\$\{LANGUAGE_CODE\}', $Language
    $generated = $generated -replace '\$\{DOMAIN\}', $Domain
    
    $contentKeys = @($content.Keys)  # <- strict mode wrapper
    foreach ($key in $contentKeys) {
        $placeholder = "`${$key}"
        $value = $content[$key]
        $generated = $generated -replace [regex]::Escape($placeholder), $value
    }
    
    # Create output directory
    $mastermindAgentsDir = Join-Path $ResolvedRoot '.mastermind/agents'
    if (-not (Test-Path $mastermindAgentsDir)) {
        New-Item -ItemType Directory -Path $mastermindAgentsDir -Force -ErrorAction Stop | Out-Null
    }
    
    $outputPath = Join-Path $mastermindAgentsDir "$AgentName.agent.md"
    $generated | Set-Content -Path $outputPath -Encoding UTF8 -ErrorAction Stop
    
    return @{
        success = $true
        agent_name = $AgentName
        agent_type = $AgentType
        language = $Language
        domain = $Domain
        output_path = $outputPath
    }
}

try {
    $result = Invoke-GenerateAgent -ProjectRoot $ProjectRoot `
                                   -AgentName $AgentName `
                                   -Language $Language `
                                   -Domain $Domain `
                                   -AgentType $AgentType `
                                   -ContentProvider $ContentProvider
    $result | ConvertTo-Json | Write-Output
    exit 0
}
catch {
    @{
        success = $false
        error = $_.Exception.Message
        error_type = $_.Exception.GetType().Name
    } | ConvertTo-Json | Write-Output
    exit 1
}
