<#
.SYNOPSIS
Safe bootstrap helpers for RAG initialization on new projects.

.DESCRIPTION
Low-level utility functions used during bootstrap to safely initialize project paths,
validate schema, and prepare RAG graph build.

All functions follow fail-fast pattern with explicit error messages.
#>

Set-StrictMode -Version Latest

function Assert-ProjectPathsConfigExists {
    <#
    .SYNOPSIS
    Verify that .mastermind/project-paths.json exists or can be created from template.
    
    .OUTPUTS
    $true if config exists; throws if cannot be created.
    #>
    param([string]$ResolvedRoot)
    
    $configPath = Join-Path $ResolvedRoot '.mastermind/project-paths.json'
    
    if (Test-Path $configPath) {
        return $true
    }
    
    $templatePath = Join-Path $ResolvedRoot '.github/agents/bootstrap-templates/project-paths.json'
    if (-not (Test-Path $templatePath)) {
        throw "Bootstrap cannot proceed: project-paths.json missing and template unavailable at $templatePath"
    }
    
    Write-Verbose "project-paths.json will be generated from template"
    return $false  # Exists but needs generation
}

function Get-ProjectPathsOrThrow {
    <#
    .SYNOPSIS
    Load project paths config or throw with helpful error.
    
    .OUTPUTS
    Parsed JSON object from .mastermind/project-paths.json
    #>
    param([string]$ResolvedRoot)
    
    $configPath = Join-Path $ResolvedRoot '.mastermind/project-paths.json'
    
    if (-not (Test-Path $configPath)) {
        throw @"
Bootstrap Error: .mastermind/project-paths.json does not exist.

This file must be created during bootstrap discovery.
Location: $configPath

Run: .github/agents/bootstrap-discovery.ps1 to initialize.
"@
    }
    
    try {
        return Get-Content -Path $configPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw "Bootstrap Error: project-paths.json is invalid JSON: $_"
    }
}

function New-ProjectPathsTemplate {
    <#
    .SYNOPSIS
    Create minimal project-paths.json for bootstrap.
    
    .OUTPUTS
    PSCustomObject with template structure
    #>
    param(
        [string]$ResolvedRoot,
        [string]$Language = 'en',
        [bool]$HasFrontend = $false,
        [bool]$HasBackend = $false,
        [bool]$HasPython = $false
    )
    
    return @{
        version = 1
        detected_at = [datetime]::UtcNow.ToString('o')
        language_code = $Language
        stacks = @{
            frontend = @{
                enabled = $HasFrontend
                framework = 'unknown'
                source_root = 'src'
                repo_root = '.'
                import_alias = '@/'
            }
            backend = @{
                enabled = $HasBackend
                framework = 'unknown'
                source_root = '.'
                specs_root = 'Specs'
            }
            python_ml = @{
                enabled = $HasPython
                frameworks = ''
                source_roots = @()
            }
        }
        feature_roots = @{
            backend_bdd = 'Features'
            frontend_bdd = 'src'
            python_bdd = 'features'
        }
    }
}

function Assert-MastermindDirectoryExists {
    <#
    .SYNOPSIS
    Ensure .mastermind/ directory exists for bootstrap outputs.
    #>
    param([string]$ResolvedRoot)
    
    $mastermindDir = Join-Path $ResolvedRoot '.mastermind'
    if (-not (Test-Path $mastermindDir)) {
        New-Item -ItemType Directory -Path $mastermindDir -Force | Out-Null
        Write-Verbose "Created .mastermind directory at $mastermindDir"
    }
}

function Test-BootstrapPrerequisites {
    <#
    .SYNOPSIS
    Check that all prerequisites for bootstrap exist:
    - .github directory
    - .github/agents/bootstrap-templates/
    - .github/agents/generators/
    
    .OUTPUTS
    $true if all prereqs exist; throws if any are missing.
    #>
    param([string]$ResolvedRoot)
    
    $checks = @(
        @{ path = '.github'; desc = 'Core bootstrap directory' }
        @{ path = '.github/agents'; desc = 'Agent runners' }
        @{ path = '.github/agents/bootstrap-templates'; desc = 'Bootstrap templates' }
        @{ path = '.github/agents/generators'; desc = 'Config/skill/agent generators' }
    )
    
    foreach ($check in $checks) {
        $fullPath = Join-Path $ResolvedRoot $check.path
        if (-not (Test-Path $fullPath)) {
            throw "Bootstrap prerequisite missing: $($check.desc) at $fullPath"
        }
    }
    
    return $true
}

Export-ModuleMember -Function @(
    'Assert-ProjectPathsConfigExists'
    'Get-ProjectPathsOrThrow'
    'New-ProjectPathsTemplate'
    'Assert-MastermindDirectoryExists'
    'Test-BootstrapPrerequisites'
)
