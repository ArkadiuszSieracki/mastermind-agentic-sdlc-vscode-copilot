#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

<#
.SYNOPSIS
Validates .mastermind/ directory schema and configuration files.

.DESCRIPTION
Checks that all required .mastermind/ configs exist and conform to expected schema.
Useful after bootstrap or when migrating projects.

.PARAMETER ProjectRoot
Target project root. Default: current directory.

.PARAMETER Mode
Validation mode: 'strict' (fail on any issue) or 'advisory' (warn only). Default: strict.

.OUTPUTS
JSON with validation results, missing fields, schema violations.
#>

param(
    [string]$ProjectRoot = '.',
    [ValidateSet('strict', 'advisory')]
    [string]$Mode = 'strict'
)

function Invoke-ValidateMastermindSchema {
    param(
        [string]$ProjectRoot,
        [string]$Mode
    )
    
    $ResolvedRoot = (Resolve-Path -Path $ProjectRoot -ErrorAction Stop).Path
    $mastermindDir = Join-Path $ResolvedRoot '.mastermind'
    
    $result = @{
        valid = $true
        mode = $Mode
        checks = @()
        errors = @()
        warnings = @()
        missing_files = @()
    }
    
    # Check .mastermind exists
    if (-not (Test-Path $mastermindDir)) {
        $result.valid = $false
        $result.errors += '.mastermind/ directory does not exist'
        return $result
    }
    
    # Required config files
    $requiredConfigs = @(
        @{ file = 'project-paths.json'; version_field = 'version' }
        @{ file = 'standards.json'; version_field = 'version' }
        @{ file = 'agent-paths.json'; version_field = 'version' }
    )
    
    foreach ($config in $requiredConfigs) {
        $configPath = Join-Path $mastermindDir $config.file
        
        if (-not (Test-Path $configPath)) {
            $result.missing_files += $config.file
            if ($Mode -eq 'strict') {
                $result.valid = $false
                $result.errors += "Missing required config: $($config.file)"
            }
            else {
                $result.warnings += "Missing config (non-critical): $($config.file)"
            }
            continue
        }
        
        # Validate JSON
        try {
            $json = Get-Content -Path $configPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
            
            # Check version field
            if ($json.$($config.version_field)) {
                $result.checks += @{ file = $config.file; status = 'valid'; version = $json.version }
            }
            else {
                $result.warnings += "Missing version field in $($config.file)"
            }
        }
        catch {
            $result.valid = $false
            $result.errors += "Invalid JSON in $($config.file): $_"
        }
    }
    
    # Check project-paths.json specific schema
    $projectPathsPath = Join-Path $mastermindDir 'project-paths.json'
    if (Test-Path $projectPathsPath) {
        try {
            $pp = Get-Content -Path $projectPathsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            
            $expectedFields = @('stacks', 'feature_roots', 'language_code')
            foreach ($field in $expectedFields) {
                if (-not $pp.$field) {
                    $result.warnings += "Missing expected field in project-paths.json: $field"
                }
            }
            
            # Check at least one stack is enabled
            $hasEnabledStack = @(
                $pp.stacks.frontend.enabled,
                $pp.stacks.backend.enabled,
                $pp.stacks.python_ml.enabled
            ) | Where-Object { $_ -eq $true } | Measure-Object | Select-Object -ExpandProperty Count
            
            if ($hasEnabledStack -eq 0) {
                $result.errors += "No stacks enabled in project-paths.json"
                $result.valid = $false
            }
        }
        catch {
            # Already reported in previous check
        }
    }
    
    # Check standards.json specific schema
    $standardsPath = Join-Path $mastermindDir 'standards.json'
    if (Test-Path $standardsPath) {
        try {
            $std = Get-Content -Path $standardsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            
            if ($std.localization.primary_language) {
                $result.checks += @{ file = 'standards.json'; field = 'localization.primary_language'; value = $std.localization.primary_language }
            }
            else {
                $result.warnings += "localization.primary_language not set in standards.json"
            }
            
            if ($std.testing.min_coverage_percent) {
                $result.checks += @{ file = 'standards.json'; field = 'testing.min_coverage_percent'; value = $std.testing.min_coverage_percent }
            }
        }
        catch {
            # Already reported
        }
    }
    
    # Check agents/skills directories (optional but recommended)
    $agentsDir = Join-Path $mastermindDir 'agents'
    $skillsDir = Join-Path $mastermindDir 'skills'
    
    if (-not (Test-Path $agentsDir)) {
        $result.warnings += ".mastermind/agents/ directory not created yet"
    }
    if (-not (Test-Path $skillsDir)) {
        $result.warnings += ".mastermind/skills/ directory not created yet"
    }
    
    if ($result.errors.Count -eq 0 -and $result.missing_files.Count -eq 0) {
        $result.summaryStatus = 'ready'
        $result.message = '.mastermind/ schema is valid and ready for use'
    }
    elseif ($result.errors.Count -eq 0) {
        $result.summaryStatus = 'acceptable'
        $result.message = '.mastermind/ is acceptable but some optional files are missing'
    }
    else {
        $result.summaryStatus = 'invalid'
        $result.message = '.mastermind/ has validation errors and must be fixed before RAG build'
    }
    
    return $result
}

try {
    $result = Invoke-ValidateMastermindSchema -ProjectRoot $ProjectRoot -Mode $Mode
    $result | ConvertTo-Json -Depth 3 | Write-Output
    exit (if ($result.valid) { 0 } else { 1 })
}
catch {
    @{
        valid = $false
        error = $_.Exception.Message
        error_type = $_.Exception.GetType().Name
    } | ConvertTo-Json | Write-Output
    exit 1
}
