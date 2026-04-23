#Requires -Version 5.1
param([string]$What = 'all')
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

<#
.SYNOPSIS
Detects runtime environment (PowerShell version, OS, available tools, modules).
#>

function Get-EnvironmentProfile {
    param([string]$What)
    
    $profile = [ordered]@{
        detected_at = ([datetime]::UtcNow.ToString('O'))
        os = [System.Environment]::OSVersion.Platform.ToString()
        ps_major = $PSVersionTable.PSVersion.Major
        ps_version = $PSVersionTable.PSVersion.ToString()
    }
    
    # Detect modules
    $modules = @{}
    foreach ($modName in @('Pester', 'PSReadLine', 'Az.Accounts')) {
        $mod = Get-Module -ListAvailable $modName | Sort-Object Version -Descending | Select-Object -First 1
        if ($mod) {
            $modules[$modName] = $mod.Version.ToString()
        }
    }
    $profile['modules_available'] = $modules
    
    # Detect tools
    $tools = @{}
    foreach ($tool in @('dotnet', 'node', 'python', 'git')) {
        $toolPath = (Get-Command $tool -ErrorAction SilentlyContinue).Source
        if ($toolPath) {
            $tools[$tool] = $toolPath
        }
    }
    $profile['tools_available'] = $tools
    
    # Capability flags
    $profile['supports_pester5plus'] = $PSVersionTable.PSVersion.Major -ge 5 -and $modules.Pester -match '^5\.'
    $profile['supports_regex_named_groups'] = $PSVersionTable.PSVersion.Major -ge 5
    $profile['supports_terrayaml'] = (Test-Path 'HKLM:\SOFTWARE\PowerShell\1\ShellIds\Microsoft.PowerShell') -or $PSVersionTable.PSVersion.Major -ge 6
    
    return $profile
}

try {
    $env = Get-EnvironmentProfile -What $What
    $env | ConvertTo-Json -Depth 2 | Write-Output
    exit 0
}
catch {
    @{
        error = $_.Exception.Message
        timestamp = ([datetime]::UtcNow.ToString('O'))
    } | ConvertTo-Json | Write-Output
    exit 1
}
