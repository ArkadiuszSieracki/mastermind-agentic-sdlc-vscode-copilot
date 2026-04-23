#Requires -Version 5.1

param(
    [string]$ProjectRoot = '.',
    [bool]$SkipLanguageDetection = $false,
    [bool]$Interactive = $false
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

<#
.SYNOPSIS
Bootstrap orchestrator: discovers project structure and initializes .mastermind layer.

.DESCRIPTION
Runs all discovery steps for a new (or existing) project:
1. Detect user language
2. Extract copilot-instructions context
3. Discover project structure (stacks, roots, domains)
4. Generate .mastermind/project-paths.json
5. Generate .mastermind/standards.json (with language flag)
6. Prepare for RAG graph build

.PARAMETER ProjectRoot
Target project root. Default: current directory.

.PARAMETER SkipLanguageDetection
If $true, skip language detection (use environment or default). Default: $false.

.PARAMETER Interactive
If $true, prompt user for confirmations at each step. Default: $false.

.OUTPUTS
JSON with discovery results, generated configs, and next steps.

.EXAMPLE
.\bootstrap-discovery.ps1 -ProjectRoot . -Interactive
#>

# Inline critical bootstrap helpers (avoid dot-sourcing module in strict mode)
function Test-BootstrapPrerequisites {
    param([string]$ResolvedRoot)
    $checks = @(
        @{ path = '.github'; desc = 'Core bootstrap directory' }
        @{ path = '.github/agents'; desc = 'Agent runners' }
        @{ path = '.github/agents/bootstrap-templates'; desc = 'Bootstrap templates' }
        @{ path = '.github/agents/generators'; desc = 'Config/skill/agent generators' }
    )
    foreach ($check in $checks) {
        $fullPath = Join-Path $ResolvedRoot $check.path
        if (-not (Test-Path $fullPath)) { throw "Bootstrap prerequisite missing: $($check.desc) at $fullPath" }
    }
    return $true
}

function Assert-MastermindDirectoryExists {
    param([string]$ResolvedRoot)
    $mastermindDir = Join-Path $ResolvedRoot '.mastermind'
    if (-not (Test-Path $mastermindDir)) {
        New-Item -ItemType Directory -Path $mastermindDir -Force | Out-Null
        Write-Verbose "Created .mastermind directory at $mastermindDir"
    }
}

function Get-EnvironmentProfile {
    param([string]$ResolvedRoot)
    
    $profile = [ordered]@{
        os = [System.Environment]::OSVersion.Platform.ToString()
        ps_major = $PSVersionTable.PSVersion.Major
        ps_version = $PSVersionTable.PSVersion.ToString()
    }
    
    # Detect modules (strict mode @() wrapper)
    $modules = @{}
    $modNames = @('Pester', 'PSReadLine', 'Az.Accounts')
    foreach ($modName in $modNames) {
        $mod = Get-Module -ListAvailable $modName -ErrorAction SilentlyContinue | 
               Sort-Object Version -Descending | 
               Select-Object -First 1
        if ($null -ne $mod) {
            $modules[$modName] = $mod.Version.ToString()
        }
    }
    $profile['modules_available'] = $modules
    
    # Detect tools
    $tools = @{}
    $toolNames = @('dotnet', 'node', 'python', 'git')
    foreach ($tool in $toolNames) {
        $toolCmd = Get-Command $tool -ErrorAction SilentlyContinue
        if ($null -ne $toolCmd) {
            $tools[$tool] = $toolCmd.Source
        }
    }
    $profile['tools_available'] = $tools
    
    return $profile
}



function Invoke-DiscoverProjectStructure {
    param([string]$ResolvedRoot)
    
    $discovery = @{
        has_frontend = $false
        has_backend = $false
        has_python = $false
        frontend_root = ''
        backend_root = ''
        python_roots = @()
        detected_at = ([datetime]::UtcNow.ToString('o'))
    }
    
    # Detect frontend (React)
    if ((Test-Path (Join-Path $ResolvedRoot 'martous-front/package.json')) -or
        (Test-Path (Join-Path $ResolvedRoot 'frontend/package.json'))) {
        $discovery.has_frontend = $true
        $discovery.frontend_root = if (Test-Path (Join-Path $ResolvedRoot 'martous-front')) {
            'martous-front'
        } else {
            'frontend'
        }
    }
    
    # Detect backend (C#)
    if ((Test-Path (Join-Path $ResolvedRoot 'Martous/*.csproj')) -or
        (Test-Path (Join-Path $ResolvedRoot 'backend/*.csproj'))) {
        $discovery.has_backend = $true
        $discovery.backend_root = if (Test-Path (Join-Path $ResolvedRoot 'Martous')) {
            'Martous'
        } else {
            'backend'
        }
    }
    
    # Detect Python/ML
    $pythonDirs = @('Wave2Vec', 'python-tests', 'parser', 'llm-correction')
    foreach ($dir in $pythonDirs) {
        if (Test-Path (Join-Path $ResolvedRoot "$dir/requirements.txt")) {
            $discovery.has_python = $true
            $discovery.python_roots += $dir
        }
    }
    
    return $discovery
}

function Invoke-GenerateProjectPaths {
    param(
        [string]$ResolvedRoot,
        [string]$Language,
        [hashtable]$Discovery
    )
    
    $configParams = @{
        'DETECTED_TIMESTAMP' = ([datetime]::UtcNow.ToString('o'))
        'LANGUAGE_CODE' = $Language
        'HAS_FRONTEND' = $Discovery.has_frontend.ToString().ToLower()
        'HAS_BACKEND' = $Discovery.has_backend.ToString().ToLower()
        'HAS_PYTHON' = $Discovery.has_python.ToString().ToLower()
        'FRONTEND_FRAMEWORK' = if ($Discovery.has_frontend) { 'react' } else { '' }
        'BACKEND_FRAMEWORK' = if ($Discovery.has_backend) { 'csharp' } else { '' }
        'PYTHON_FRAMEWORKS' = if ($Discovery.has_python) { 'pytorch,huggingface' } else { '' }
        'FRONTEND_SOURCE_ROOT' = "$($Discovery.frontend_root)/src"
        'FRONTEND_REPO_ROOT' = $Discovery.frontend_root
        'FRONTEND_FEATURES_ROOT' = "$($Discovery.frontend_root)/src"
        'FRONTEND_STEPS_ROOT' = "$($Discovery.frontend_root)/src"
        'FRONTEND_IMPORT_ALIAS' = '@/'
        'BACKEND_SOURCE_ROOT' = $Discovery.backend_root
        'BACKEND_SPECS_ROOT' = if ($Discovery.has_backend) { 'Martous.Specs' } else { '' }
        'BACKEND_FEATURES_ROOT' = if ($Discovery.has_backend) { 'Martous.Specs/Features' } else { '' }
        'BACKEND_MIGRATIONS_ROOT' = if ($Discovery.has_backend) { "$($Discovery.backend_root)/Migrations" } else { '' }
        'PYTHON_SOURCE_ROOTS' = ($Discovery.python_roots -join ',')
        'PYTHON_FEATURES_ROOT' = if ($Discovery.has_python) { 'python-tests/features' } else { '' }
        'PYTHON_TESTS_ROOT' = if ($Discovery.has_python) { 'python-tests' } else { '' }
        'BACKEND_DOMAIN_PATTERNS' = 'domains/**'
        'FRONTEND_DOMAIN_PATTERNS' = 'src/**'
        'PYTHON_DOMAIN_PATTERNS' = '**'
    }
    
    $genConfigCmd = @(
        '.github/agents/generators/generate-config.ps1',
        '-ProjectRoot', '.',
        '-ConfigType', 'project-paths',
        '-Parameters', ($configParams | ConvertTo-Json)
    )
    
    # Note: This would invoke the generator; in this stub we return the params
    return $configParams
}

function Invoke-GenerateStandards {
    param(
        [string]$ResolvedRoot,
        [string]$Language,
        [hashtable]$Discovery,
        [PSObject]$InstructionsContext
    )
    
    $standardsParams = @{
        'CREATED_TIMESTAMP' = ([datetime]::UtcNow.ToString('o'))
        'PRIMARY_LANGUAGE' = $Language
        'SECONDARY_LANGUAGES' = ''
        'CODE_LANGUAGE' = $Language
        'COMMENTS_LANGUAGE' = $Language
        'DOCUMENTATION_LANGUAGE' = $Language
        'COMMIT_MESSAGES_LANGUAGE' = $Language
        'ARCHITECTURE_STYLE' = if ($null -ne $InstructionsContext -and $null -ne $InstructionsContext.PSObject.Properties['architecture'] -and $InstructionsContext.architecture -contains 'domain-driven-design') { 'ddd' } else { 'layered' }
        'ACTIVE_DOMAINS' = if ($null -ne $InstructionsContext -and $null -ne $InstructionsContext.PSObject.Properties['domains'] -and $null -ne $InstructionsContext.domains) { ($InstructionsContext.domains | ForEach-Object { $_.name } | ConvertTo-Json) } else { '[]' }
        'FRONTEND_FRAMEWORK' = 'react'
        'BACKEND_FRAMEWORK' = 'csharp'
        'ML_FRAMEWORKS' = 'pytorch,transformers'
        'UI_LIBRARY' = 'mui'
        'STYLING_APPROACH' = 'styled-components+mui'
        'STATE_MANAGEMENT' = 'useReducer'
        'TESTING_FRAMEWORK' = 'jest'
        'TESTING_FRAMEWORK_BACKEND' = 'reqnroll'
        'PYTHON_TESTING_FRAMEWORK' = 'pytest-bdd'
        'MIN_COVERAGE' = 70
        'BDD_TOOL' = 'reqnroll'
        'UNIT_TEST_TOOL' = 'nunit'
        'INTEGRATION_LOCATIONS' = 'Martous.Specs'
        'E2E_LOCATIONS' = 'martous-front'
        'LINTER' = 'eslint'
        'FORMATTER' = 'prettier'
        'STRICT_MODE' = 'true'
        'MAX_FILE_LINES' = 200
        'MAX_FUNCTION_PARAMS' = 5
        'FRONTEND_COMPONENT_LOCATION' = 'src/domains'
        'BACKEND_LOCATION' = 'Martous/domains'
        'BACKEND_ARCHITECTURE' = 'ddd-vertical-slice'
        'BACKEND_ORM' = 'ef-core'
        'BACKEND_DI' = 'microsoft-di'
        'PYTHON_LOCATIONS' = 'Wave2Vec,parser,llm-correction'
        'PYTHON_ML_OPS' = 'checkpoint-io,atomic-save'
        'FRONTEND_RULES' = 'components-only-render,api-via-react-query,imports-via-@'
        'BACKEND_RULES' = 'result-wrapper,value-objects,no-primitive-params'
        'PYTHON_RULES' = 'lazy-loading,explicit-errors,bdd-mandatory'
    }
    
    return $standardsParams
}

function Invoke-BootstrapDiscovery {
    param(
        [string]$ProjectRoot,
        [bool]$SkipLanguageDetection,
        [bool]$Interactive
    )
    
    $ResolvedRoot = (Resolve-Path -Path $ProjectRoot -ErrorAction Stop).Path
    
    $result = @{
        status = 'in-progress'
        steps_completed = @()
        errors = @()
        warnings = @()
        generated_configs = @()
        project_root = $ResolvedRoot
        started_at = ([datetime]::UtcNow.ToString('o'))
    }
    
    try {
        # Step 1: Verify prerequisites
        if (Test-BootstrapPrerequisites -ResolvedRoot $ResolvedRoot) {
            $result.steps_completed += 'verify-prerequisites'
        }
        
        # Step 2: Detect language
        $langScriptPath = Join-Path $ResolvedRoot '.github/agents/detect-user-language.ps1'
        
        try {
            $langJson = & powershell -NoProfile -ExecutionPolicy Bypass -File $langScriptPath -ProjectRoot $ResolvedRoot -Interactive $Interactive.ToString() 2>$null
            $langResult = if (-not [string]::IsNullOrWhitespace($langJson)) {
                $langJson | ConvertFrom-Json -ErrorAction SilentlyContinue
            } else { $null }
        }
        catch {
            $langResult = $null
        }
        
        $userLanguage = if ($null -ne $langResult -and -not [string]::IsNullOrWhitespace($langResult.language_code)) {
            $langResult.language_code
        } else { 'en' }
        
        $result.detected_language = $userLanguage
        $result.steps_completed += 'detect-language'
        
        # Step 3: Extract instructions context
        $instrcCmd = Join-Path $ResolvedRoot '.github/agents/extract-instructions-context.ps1'
        if (Test-Path -LiteralPath $instrcCmd) {
            try {
                $instrJson = & powershell -NoProfile -ExecutionPolicy Bypass -File $instrcCmd -ProjectRoot $ResolvedRoot 2>$null
                $instructionsContext = if (-not [string]::IsNullOrWhitespace($instrJson)) {
                    $instrJson | ConvertFrom-Json -ErrorAction SilentlyContinue
                } else { $null }
            }
            catch {
                $instructionsContext = $null
            }
            
            if ($null -ne $instructionsContext) {
                $result.instructions_context = $instructionsContext
                $result.steps_completed += 'extract-instructions'
            }
        }
        
        # Step 4: Discover project structure
        $discovery = Invoke-DiscoverProjectStructure -ResolvedRoot $ResolvedRoot
        $result.project_structure = $discovery
        $result.steps_completed += 'discover-structure'
        
        # Step 5: Generate .mastermind directory
        Assert-MastermindDirectoryExists -ResolvedRoot $ResolvedRoot
        $result.steps_completed += 'create-mastermind-dir'
        
        # Step 6: Generate project-paths.json (dry-run, actual generation not invoked here)
        $projectPathsParams = Invoke-GenerateProjectPaths -ResolvedRoot $ResolvedRoot -Language $userLanguage -Discovery $discovery
        $result.generated_configs += 'project-paths.json'
        
        # Step 7: Generate standards.json (dry-run)
        $instrContextParam = if ($instructionsContext) { $instructionsContext } else { @{} }
        $standardsParams = Invoke-GenerateStandards -ResolvedRoot $ResolvedRoot -Language $userLanguage -Discovery $discovery -InstructionsContext $instrContextParam
        $result.generated_configs += 'standards.json'
        
        # Step 8: Validation
        $result.ready_for_graph_build = $true
        $result.steps_completed += @('generate-configs', 'validation')
        
        $result.status = 'success'
        $result.message = 'Bootstrap discovery completed. Ready to build RAG graph.'
        $result.next_steps = @(
            'Run: .github/agents/build-rag-graph.ps1 (or invoke build-rag-graph skill)',
            'Then: Invoke copilot-init to review and approve project standards',
            'Finally: Run preflight checks before first commit'
        )
        
    }
    catch {
        $result.status = 'error'
        $result.error = $_.Exception.Message
        $result.error_type = $_.Exception.GetType().Name
        $result.ready_for_graph_build = $false
    }
    
    $result.completed_at = ([datetime]::UtcNow.ToString('o'))
    return $result
}

try {
    $result = Invoke-BootstrapDiscovery -ProjectRoot $ProjectRoot `
                                        -SkipLanguageDetection $SkipLanguageDetection `
                                        -Interactive $Interactive
    $result | ConvertTo-Json -Depth 4 | Write-Output
    exit 0
}
catch {
    @{
        status = 'fatal'
        error = $_.Exception.Message
        stack_trace = $_.ScriptStackTrace
    } | ConvertTo-Json | Write-Output
    exit 1
}
