Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$buildScript = Join-Path $scriptDir 'build-rag-graph.ps1'
$refreshScript = Join-Path $scriptDir 'refresh-rag-sections.ps1'
$validateScript = Join-Path $scriptDir 'validate-rag-graph.ps1'

if (-not (Test-Path $buildScript)) {
    throw "Missing script: $buildScript"
}

if (-not (Test-Path $refreshScript)) {
    throw "Missing script: $refreshScript"
}

if (-not (Test-Path $validateScript)) {
    throw "Missing script: $validateScript"
}

Write-Host ''
Write-Host '==> Refresh index and summaries'
& $refreshScript -ProjectRoot '.' -OutputDir '.mastermind' -Scope 'index-and-summaries' -MaxCodeFiles 4000

Write-Host ''
Write-Host '==> Validate graph'
$validation = & $validateScript -ProjectRoot '.' -RagDir '.github/agents/rag' -FailOnPathLikeDomain -EmitJson | ConvertFrom-Json
Write-Host ("Checked nodes: " + [string]$validation.checked_nodes)
Write-Host ("Stale entries: " + [string]$validation.stale_count)
Write-Host ("Path-like domains: " + [string]$validation.path_like_domain_count)

if ([int]$validation.path_like_domain_count -gt 0) {
    Write-Host ''
    Write-Host 'ERROR: path-like domains detected in graph.'
    $validation.path_like_domain_nodes | Select-Object -First 10 | ForEach-Object {
        Write-Host ("  - " + [string]$_.id + " (domain: " + [string]$_.domain + ")")
    }
    if ([int]$validation.path_like_domain_count -gt 10) {
        Write-Host ("  ... and " + ([int]$validation.path_like_domain_count - 10) + " more")
    }
    Write-Host 'Run: .github/agents/repair-rag-domain-data.ps1'
    throw ("RAG validation: " + [string]$validation.path_like_domain_count + " path-like domains detected.")
}

if ([int]$validation.stale_count -gt 0) {
    Write-Host ''
    Write-Host 'WARNING: stale entries detected after selective refresh.'
    Write-Host 'Domain data (decisions, workflows) has been preserved.'
    Write-Host ''
    Write-Host 'Stale entries summary:'
    $validation.stale_nodes | Select-Object -First 10 | ForEach-Object {
        Write-Host ("  - " + [string]$_.id + " (reason: " + [string]$_.reason + ")")
    }
    if ([int]$validation.stale_count -gt 10) {
        Write-Host ("  ... and " + ([int]$validation.stale_count - 10) + " more")
    }
    Write-Host ''
    Write-Host 'Options:'
    Write-Host '  1. If stale entries are old artifacts, run full rebuild:'
    Write-Host '       .github/agents/build-rag-graph.ps1 -ProjectRoot . -OutputDir .github/agents/rag'
    Write-Host '  2. Or try incremental rebuild on specific domains:'
    Write-Host '       .github/agents/build-rag-graph.ps1 -Incremental -AllowAutomaticFullRebuild'
    Write-Host ''
    throw ("RAG validation: " + [string]$validation.stale_count + " stale entries remain. Choose rebuild strategy above.")
}

Write-Host ''
Write-Host 'DONE: RAG index and summaries refreshed.'
