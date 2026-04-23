#Requires -Version 5.1
param(
    [string]$ProjectRoot = '.',
    [string]$InstructionsPath = ''
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

<#
.SYNOPSIS
Extracts structured context from copilot-instructions.md

.DESCRIPTION
Parses copilot-instructions.md (or any custom instructions file) and extracts:
- Code style rules
- Architecture decisions
- Testing requirements
- Language preferences
- Domain markers

Returns as JSON structure for bootstrap use.

.PARAMETER ProjectRoot
Target project root. Default: current directory.

.PARAMETER InstructionsPath
Path to instructions file. Default: .github/copilot-instructions.md

.OUTPUTS
Object with sections: architecture, testing, code_style, languages, domains.
#>

function Invoke-ExtractInstructionsContext {
    param(
        [string]$ProjectRoot,
        [string]$InstructionsPath
    )
    
    $ResolvedRoot = (Resolve-Path -Path $ProjectRoot -ErrorAction Stop).Path
    
    if (-not $InstructionsPath) {
        $InstructionsPath = Join-Path $ResolvedRoot '.github/copilot-instructions.md'
    }
    
    if (-not (Test-Path -LiteralPath $InstructionsPath)) {
        throw "Instructions file not found: $InstructionsPath"
    }
    
    $content = Get-Content -Path $InstructionsPath -Raw -Encoding UTF8 -ErrorAction Stop
    if ([string]::IsNullOrWhitespace($content)) {
        throw "Instructions file is empty: $InstructionsPath"
    }
    
    # Extract sections via regex patterns
    $sections = @{
        architecture = @()
        testing = @()
        code_style = @()
        languages = @()
        domains = @()
    }
    
    # Extract language hints (lines with Polish/English indicators)
    if (-not [string]::IsNullOrWhitespace($content) -and $content -match 'Pisz do mnie po polsku') {
        $sections.languages += 'polish'
    }
    if (-not [string]::IsNullOrWhitespace($content) -and $content -match 'React|TypeScript|frontend') {
        $sections.languages += 'typescript'
    }
    if (-not [string]::IsNullOrWhitespace($content) -and $content -match 'C#|backend|\.NET') {
        $sections.languages += 'csharp'
    }
    if (-not [string]::IsNullOrWhitespace($content) -and $content -match 'Python|pytest|Wave2Vec') {
        $sections.languages += 'python'
    }
    
    # Extract architecture hints (DDD, domains, etc)
    if (-not [string]::IsNullOrWhitespace($content) -and $content -match 'domenowo|domain|ARCHITEKTURA DOMENOWA') {
        $sections.architecture += 'domain-driven-design'
    }
    if (-not [string]::IsNullOrWhitespace($content) -and $content -match 'komponenty|component-purity') {
        $sections.architecture += 'pure-components'
    }
    if (-not [string]::IsNullOrWhitespace($content) -and $content -match '200 linii|god files|split') {
        $sections.architecture += 'file-size-constraints'
    }
    
    # Extract testing hints
    if (-not [string]::IsNullOrWhitespace($content) -and $content -match 'Reqnroll|BDD|pytest-bdd|Cucumber') {
        $sections.testing += 'bdd-mandatory'
    }
    if (-not [string]::IsNullOrWhitespace($content) -and $content -match '70%|coverage') {
        $sections.testing += 'coverage-gate'
    }
    if (-not [string]::IsNullOrWhitespace($content) -and $content -match 'unit test|integration') {
        $sections.testing += 'multi-level-testing'
    }
    
    # Extract code style hints
    if (-not [string]::IsNullOrWhitespace($content) -and $content -match 'DRY|KISS|SOLID') {
        $sections.code_style += 'dry-kiss-solid'
    }
    if (-not [string]::IsNullOrWhitespace($content) -and $content -match 'Type hints|tsconfig|strict') {
        $sections.code_style += 'strict-typing'
    }
    if (-not [string]::IsNullOrWhitespace($content) -and $content -match 'theme|MUI|styled-components') {
        $sections.code_style += 'centralized-styling'
    }
    
    # Extract domain markers: patterns that identify code domains
    if (-not [string]::IsNullOrWhitespace($content) -and $content -match 'martous-front|react') {
        $sections.domains += @{ name = 'frontend'; markers = @('martous-front', 'src') }
    }
    if (-not [string]::IsNullOrWhitespace($content) -and $content -match 'Martous[/\\]') {
        $sections.domains += @{ name = 'backend'; markers = @('Martous', 'C#', '.csproj') }
    }
    if (-not [string]::IsNullOrWhitespace($content) -and $content -match 'Wave2Vec|Python|pytorch|transformers') {
        $sections.domains += @{ name = 'ml'; markers = @('Wave2Vec', 'Python', 'pytest') }
    }
    
    # Build domains array with proper @() wrapper
    [object[]]$domainsArray = @()
    if ($null -ne $sections.domains -and $sections.domains.Count -gt 0) {
        $domainsArray = @($sections.domains)
    }
    
    return @{
        source = $InstructionsPath
        parsed_at = [datetime]::UtcNow.ToString('o')
        architecture = @($sections.architecture | Select-Object -Unique)
        testing = @($sections.testing | Select-Object -Unique)
        code_style = @($sections.code_style | Select-Object -Unique)
        languages = @($sections.languages | Select-Object -Unique)
        domains = $domainsArray
        has_frontend = ('typescript' -in $sections.languages)
        has_backend = ('csharp' -in $sections.languages)
        has_python = ('python' -in $sections.languages)
    }
}

try {
    $result = Invoke-ExtractInstructionsContext -ProjectRoot $ProjectRoot -InstructionsPath $InstructionsPath
    if ($null -ne $result) {
        $result | ConvertTo-Json -Depth 3 -ErrorAction Stop | Write-Output
    }
    exit 0
}
catch {
    @{
        success = $false
        error = $_.Exception.Message
        error_type = $_.Exception.GetType().Name
        architecture = @()
        testing = @()
        code_style = @()
        languages = @('en')
        domains = @()
    } | ConvertTo-Json | Write-Output
    exit 0
}
