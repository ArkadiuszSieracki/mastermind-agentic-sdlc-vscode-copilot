#Requires -Version 5.1

param(
    [string]$ProjectRoot = '.',
    [string]$SkillName = '',
    [string]$Language = 'en',
    [string]$Domain = 'general',
    [scriptblock]$ContentProvider = $null
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

<#
.SYNOPSIS
Generates project-specific skill files during bootstrap.

.DESCRIPTION
Fills SKILL.template.md with localized content and writes to .mastermind/skills/.
Environment-aware: adapts template to PowerShell version and available modules.
#>

.PARAMETER ProjectRoot
Target project root. Default: current directory.

.PARAMETER SkillName
Name of the skill to generate (e.g., 'component-purity', 'ddd-quality').

.PARAMETER Language
Target language code (e.g., 'en', 'pl'). Default: 'en'.

.PARAMETER Domain
Domain tag for the skill (e.g., 'frontend', 'backend', 'testing').

.PARAMETER ContentProvider
Script block or path to function that returns localized content.
If not provided, uses generic skeleton.

.EXAMPLE
  .\generate-skill.ps1 -SkillName 'component-purity' -Language 'pl' -Domain 'frontend'
#>

param(
    [string]$ProjectRoot = '.',
    [string]$SkillName = '',
    [string]$Language = 'en',
    [string]$Domain = 'general',
    [scriptblock]$ContentProvider = $null
)

function Get-LocalizedSkillContent {
    param(
        [string]$SkillName,
        [string]$Language,
        [string]$Domain
    )
    
    # Fallback generic skeleton
    $generic = @{
        SKILL_PURPOSE_LOCALIZED = "Purpose of skill: $SkillName (language: $Language)"
        SKILL_WHEN_TO_USE_LOCALIZED = "Use this skill when working on $Domain code."
        SKILL_HOW_IT_WORKS_LOCALIZED = "This skill guides you through best practices for $Domain."
        SKILL_EXAMPLES_LOCALIZED = "Example: Apply this to $Domain files."
        SKILL_CONSTRAINTS_LOCALIZED = "Constraints apply based on project standards."
        SKILL_RELATED_LOCALIZED = "Related skills: project-standards-capture, preflight-profile-setup"
    }
    
    return $generic
}

function Invoke-GenerateSkill {
    param(
        [string]$ProjectRoot,
        [string]$SkillName,
        [string]$Language,
        [string]$Domain,
        [scriptblock]$ContentProvider
    )
    
    if ([string]::IsNullOrWhitespace($SkillName)) {
        throw "SkillName parameter is required"
    }
    
    $ResolvedRoot = (Resolve-Path -Path $ProjectRoot -ErrorAction Stop).Path
    $TemplateDir = Join-Path $ResolvedRoot '.github/agents/bootstrap-templates'
    $TemplateFile = Join-Path $TemplateDir 'SKILL.template.md'
    
    if (-not (Test-Path $TemplateFile)) {
        throw "Template not found: $TemplateFile"
    }
    
    # Read template with encoding handling
    $templateContent = Get-Content -Path $TemplateFile -Raw -Encoding UTF8 -ErrorAction Stop
    if ([string]::IsNullOrWhitespace($templateContent)) {
        throw "Template is empty: $TemplateFile"
    }
    
    # Get localized content
    if ($null -ne $ContentProvider) {
        $content = & $ContentProvider -SkillName $SkillName -Language $Language -Domain $Domain
    }
    else {
        $content = Get-LocalizedSkillContent -SkillName $SkillName -Language $Language -Domain $Domain
    }
    
    # Validate content is not null (strict mode)
    if ($null -eq $content) {
        throw "ContentProvider returned null for skill $SkillName"
    }
    
    # Apply substitutions (strict mode @() wrapper for Keys)
    $generated = $templateContent
    $generated = $generated -replace '\$\{SKILL_NAME\}', $SkillName
    $generated = $generated -replace '\$\{LANGUAGE_CODE\}', $Language
    $generated = $generated -replace '\$\{DOMAIN\}', $Domain
    
    $contentKeys = @($content.Keys)  # <- strict mode wrapper
    foreach ($key in $contentKeys) {
        $placeholder = "`${$key}"
        $value = $content[$key]
        $generated = $generated -replace [regex]::Escape($placeholder), $value
    }
    
    # Create output directory
    $mastermindSkillsDir = Join-Path $ResolvedRoot ".mastermind/skills/$SkillName"
    if (-not (Test-Path $mastermindSkillsDir)) {
        New-Item -ItemType Directory -Path $mastermindSkillsDir -Force -ErrorAction Stop | Out-Null
    }
    
    $outputPath = Join-Path $mastermindSkillsDir 'SKILL.md'
    $generated | Set-Content -Path $outputPath -Encoding UTF8 -ErrorAction Stop
    
    return @{
        success = $true
        skill_name = $SkillName
        language = $Language
        domain = $Domain
        output_path = $outputPath
    }
}

try {
    $result = Invoke-GenerateSkill -ProjectRoot $ProjectRoot `
                                   -SkillName $SkillName `
                                   -Language $Language `
                                   -Domain $Domain `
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
