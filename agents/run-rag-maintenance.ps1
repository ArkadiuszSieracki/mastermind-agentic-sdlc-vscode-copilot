param(
    [string]$ProjectRoot = '.',
    [string]$RagDir = '.mastermind',
    [ValidateSet('quick', 'full', 'incremental', 'refresh-index', 'refresh-summaries', 'refresh-index-and-summaries')]
    [string]$Mode = 'quick',
    [int]$MaxCodeFiles = 4000,
    [string[]]$ChangedPaths = @(),
    [switch]$SkipUsefulnessReport
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$buildScript = Join-Path $scriptDir 'build-rag-graph.ps1'
$refreshScript = Join-Path $scriptDir 'refresh-rag-sections.ps1'
$validateScript = Join-Path $scriptDir 'validate-rag-graph.ps1'
$qualityScript  = Join-Path $scriptDir 'validate-rag-quality.ps1'
$reportScript   = Join-Path $scriptDir 'report-rag-usefulness.ps1'

foreach ($required in @($buildScript, $refreshScript, $validateScript, $qualityScript, $reportScript)) {
    if (-not (Test-Path $required)) {
        throw "Missing script: $required"
    }
}

function Write-Step {
    param([string]$Message)
    Write-Host ''
    Write-Host ("==> " + $Message)
}

function Run-Build {
    param(
        [switch]$Incremental,
        [switch]$AllowAutomaticFullRebuild,
        [string[]]$LocalChangedPaths = @()
    )

    $args = @{
        ProjectRoot = $ProjectRoot
        OutputDir = $RagDir
        MaxCodeFiles = $MaxCodeFiles
    }

    if ($Incremental) {
        $args.Incremental = $true
    }

    if ($AllowAutomaticFullRebuild) {
        $args.AllowAutomaticFullRebuild = $true
    }

    if ($LocalChangedPaths.Count -gt 0) {
        $args.ChangedPaths = $LocalChangedPaths
    }

    & $buildScript @args
}

function Run-Refresh {
    param([string]$Scope)

    & $refreshScript -ProjectRoot $ProjectRoot -OutputDir $RagDir -Scope $Scope -MaxCodeFiles $MaxCodeFiles
}

function Run-Validate {
    $result = & $validateScript -ProjectRoot $ProjectRoot -RagDir $RagDir -FailOnPathLikeDomain -EmitJson | ConvertFrom-Json
    Write-Host ("Checked nodes: " + [string]$result.checked_nodes)
    Write-Host ("Stale entries: " + [string]$result.stale_count)
    Write-Host ("Path-like domains: " + [string]$result.path_like_domain_count)

    if ([int]$result.path_like_domain_count -gt 0) {
        throw ("RAG path-like domains detected: " + [string]$result.path_like_domain_count + ". Run repair-rag-domain-data.ps1 and fix source normalization.")
    }

    if ([int]$result.stale_count -gt 0) {
        throw ("RAG stale entries detected: " + [string]$result.stale_count + ". Run full rebuild mode.")
    }
}

function Run-UsefulnessReport {
    if ($SkipUsefulnessReport) {
        Write-Host 'Usefulness report skipped.'
        return
    }

    & $reportScript
}

switch ($Mode) {
    'quick' {
        Write-Step 'Refresh index-and-summaries'
        Run-Refresh -Scope 'index-and-summaries'
    }
    'full' {
        Write-Step 'Full RAG rebuild'
        Run-Build
    }
    'incremental' {
        Write-Step 'Incremental RAG rebuild'
        Run-Build -Incremental -AllowAutomaticFullRebuild -LocalChangedPaths $ChangedPaths
    }
    'refresh-index' {
        Write-Step 'Refresh index only'
        Run-Refresh -Scope 'index'
    }
    'refresh-summaries' {
        Write-Step 'Refresh summaries only'
        Run-Refresh -Scope 'summaries'
    }
    'refresh-index-and-summaries' {
        Write-Step 'Refresh index-and-summaries'
        Run-Refresh -Scope 'index-and-summaries'
    }
    default {
        throw ("Unsupported mode: " + $Mode)
    }
}

Write-Step 'Validate RAG graph'
Run-Validate

Write-Step 'Validate RAG quality'
& $qualityScript -ProjectRoot $ProjectRoot -RagDir $RagDir

Write-Step 'RAG usefulness report'
Run-UsefulnessReport

Write-Host ''
Write-Host 'DONE: RAG maintenance completed.'
