#Requires -Version 5.1

param(
    [string]$ProjectRoot = '.',
    [bool]$Interactive = $false
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-DetectUserLanguage {
    param(
        [string]$ProjectRoot,
        [bool]$Interactive
    )
    
    $detectionOrder = @()
    $detectedLanguage = $null
    $detectionMethod = ''
    
    # Step 1: Check environment variable
    if ($env:COPILOT_LANGUAGE_PREFERENCE) {
        $detectedLanguage = $env:COPILOT_LANGUAGE_PREFERENCE
        $detectionMethod = 'environment_variable'
        $detectionOrder += "Environment: COPILOT_LANGUAGE_PREFERENCE=$detectedLanguage"
    }
    
    # Step 2: Check .mastermind/standards.json if exists (already initialized)
    if (-not $detectedLanguage) {
        $ResolvedRoot = (Resolve-Path -Path $ProjectRoot -ErrorAction SilentlyContinue).Path
        if (-not [string]::IsNullOrWhitespace($ResolvedRoot)) {
            $standardsPath = Join-Path $ResolvedRoot '.mastermind/standards.json'
            if (Test-Path -LiteralPath $standardsPath) {
                try {
                    $standards = Get-Content -Path $standardsPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                    if ($null -ne $standards -and $null -ne $standards.localization -and -not [string]::IsNullOrWhitespace($standards.localization.primary_language)) {
                        $detectedLanguage = $standards.localization.primary_language
                        $detectionMethod = 'existing_standards'
                        $detectionOrder += "Existing standards.json: primary_language=$detectedLanguage"
                    }
                }
                catch {
                    $detectionOrder += "Could not parse standards.json: $($_.Exception.Message)"
                }
            }
        }
    }
    
    # Step 3: Check OS culture
    if (-not $detectedLanguage) {
        $osLang = (Get-UICulture).TwoLetterISOLanguageName
        if ($null -ne $osLang -and $osLang -eq 'pl') {
            $detectedLanguage = 'pl'
            $detectionMethod = 'os_culture'
            $detectionOrder += "OS Culture: $osLang"
        }
        elseif ($null -ne $osLang -and $osLang -eq 'en') {
            $detectedLanguage = 'en'
            $detectionMethod = 'os_culture'
            $detectionOrder += "OS Culture: $osLang"
        }
    }
    
    # Step 4: Default to English
    if ([string]::IsNullOrWhitespace($detectedLanguage)) {
        $detectedLanguage = 'en'
        $detectionMethod = 'default'
        $detectionOrder += "Using default: English"
    }
    
    # Step 5: Interactive confirmation if requested
    $confirmed = $detectedLanguage
    $interactive_confirm = $false
    
    if ($Interactive) {
        Write-Host "Detected language: $detectedLanguage (via $detectionMethod)"
        Write-Host "Confirm? (y/n, or type language code)" -ForegroundColor Yellow
        $input = Read-Host "Input"
        
        if (-not [string]::IsNullOrWhitespace($input)) {
            if ($input -match '^(en|pl|es|fr|de|it|ja|zh)$') {
                $confirmed = $input
                $interactive_confirm = $true
            }
            elseif ($input -eq 'n') {
                Write-Host "Languages supported: en, pl, es, fr, de, it, ja, zh"
                $lang = Read-Host "Enter language code"
                if (-not [string]::IsNullOrWhitespace($lang) -and $lang -match '^(en|pl|es|fr|de|it|ja|zh)$') {
                    $confirmed = $lang
                    $interactive_confirm = $true
                }
            }
        }
    }
    
    return @{
        language_code = $confirmed
        detected_language = $detectedLanguage
        detection_method = $detectionMethod
        interactive_confirmation = $interactive_confirm
        detection_order = @($detectionOrder)
    }
}

try {
    $result = Invoke-DetectUserLanguage -ProjectRoot $ProjectRoot -Interactive $Interactive
    if ($null -ne $result) {
        $result | ConvertTo-Json -Depth 2 | Write-Output
    }
    exit 0
}
catch {
    @{
        success = $false
        error = $_.Exception.Message
        error_type = $_.Exception.GetType().Name
        language_code = 'en'
    } | ConvertTo-Json | Write-Output
    exit 0
}
