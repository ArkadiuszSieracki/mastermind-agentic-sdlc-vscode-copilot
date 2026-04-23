#Requires -Version 5.1

param(
    [string]$ProjectRoot = '.',
    [ValidateSet('project-paths', 'standards', 'preflights')]
    [string]$ConfigType = '',
    [hashtable]$Parameters = @{},
    [string]$OutputPath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

<#
.SYNOPSIS
Generates project configuration files from templates during bootstrap.

.DESCRIPTION
Fills bootstrap templates with user-provided values.
Adapts template based on environment (PowerShell version, available modules).
#>

.PARAMETER ProjectRoot
Target project root directory. Default: current directory.

.PARAMETER ConfigType
Type of config to generate: 'project-paths', 'standards', or 'preflights'. 

.PARAMETER Parameters
Hash table of substitution values for template placeholders.

.PARAMETER OutputPath
Target file path. Default: .mastermind/<config-name>.json

.EXAMPLE
  Invoke-GenerateConfig -ConfigType 'project-paths' -Parameters @{
    DETECTED_TIMESTAMP = [datetime]::UtcNow.ToString('o')
    LANGUAGE_CODE = 'pl'
    HAS_FRONTEND = 'true'
    FRONTEND_FRAMEWORK = 'react'
    FRONTEND_SOURCE_ROOT = 'martous-front/src'
  }
#>

param(
    [string]$ProjectRoot = '.',
    [ValidateSet('project-paths', 'standards', 'preflights')]
    [string]$ConfigType = '',
    [hashtable]$Parameters = @{},
    [string]$OutputPath = ''
)

function Invoke-GenerateConfig {
    param(
        [string]$ProjectRoot,
        [string]$ConfigType,
        [hashtable]$Parameters,
        [string]$OutputPath
    )
    
    $ResolvedRoot = (Resolve-Path -Path $ProjectRoot -ErrorAction Stop).Path
    $TemplateDir = Join-Path $ResolvedRoot '.github/agents/bootstrap-templates'
    
    # Validate template exists
    $templateFile = Join-Path $TemplateDir "$ConfigType.json"
    if (-not (Test-Path $templateFile)) {
        throw "Template not found: $templateFile"
    }
    
    # Read template (with encoding handling)
    try {
        $templateContent = Get-Content -Path $templateFile -Raw -Encoding UTF8 -ErrorAction Stop
    }
    catch {
        throw "Failed to read template: $_"
    }
    
    if ([string]::IsNullOrWhitespace($templateContent)) {
        throw "Template is empty: $templateFile"
    }
    
    # Apply substitutions (strict mode @() wrapper)
    $generated = $templateContent
    $substitutions = @($Parameters.Keys)  # <- strict mode wrapper
    
    foreach ($key in $substitutions) {
        $placeholder = "`${$key}"
        $value = $Parameters[$key]
        
        # Escape JSON special chars if value is string
        if ($value -is [string]) {
            $value = $value `
                -replace '\\', '\\' `
                -replace '"', '\"' `
                -replace "`n", '\n' `
                -replace "`r", '\r' `
                -replace "`t", '\t'
        }
        
        $generated = $generated -replace [regex]::Escape($placeholder), $value
    }
    
    # Validate JSON structure
    try {
        $generated | ConvertFrom-Json -ErrorAction Stop | Out-Null
    }
    catch {
        throw "Generated JSON is invalid: $_"
    }
    
    # Determine output path
    if ([string]::IsNullOrWhitespace($OutputPath)) {
        $mastermindDir = Join-Path $ResolvedRoot '.mastermind'
        if (-not (Test-Path $mastermindDir)) {
            New-Item -ItemType Directory -Path $mastermindDir -ErrorAction Stop | Out-Null
        }
        $OutputPath = Join-Path $mastermindDir "$ConfigType.json"
    }
    
    # Write output with error handling
    try {
        $generated | Set-Content -Path $OutputPath -Encoding UTF8 -ErrorAction Stop
    }
    catch {
        throw "Failed to write config: $_"
    }
    
    return @{
        success = $true
        output_path = $OutputPath
        config_type = $ConfigType
        size_bytes = $generated.Length
    }
}


try {
    if ([string]::IsNullOrWhitespace($ConfigType)) {
        throw "ConfigType parameter is required (project-paths, standards, or preflights)"
    }
    
    $result = Invoke-GenerateConfig -ProjectRoot $ProjectRoot -ConfigType $ConfigType -Parameters $Parameters -OutputPath $OutputPath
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
