param(
    [string]$ProjectRoot = '.',
    [string]$OutputDir = '.mastermind',
    [ValidateSet('index', 'summaries', 'index-and-summaries')]
    [string]$Scope = 'index-and-summaries',
    [int]$MaxCodeFiles = 4000,
    [switch]$EmitJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$buildScript = Join-Path $scriptDir 'build-rag-graph.ps1'
if (-not (Test-Path $buildScript)) {
    throw "Missing build script: $buildScript"
}

$args = @{
    ProjectRoot = $ProjectRoot
    OutputDir = $OutputDir
    MaxCodeFiles = $MaxCodeFiles
    PartialRebuildScope = $Scope
}

if ($EmitJson) {
    $args.EmitJson = $true
    & $buildScript @args
    return
}

$result = & $buildScript @args -EmitJson | ConvertFrom-Json
if ([string]$result.mode -eq 'fallback-full-required') {
    throw [string]$result.recommendation
}

Write-Output "RAG refresh completed: scope=$([string]$result.scope) nodes=$([int]$result.node_count) edges=$([int]$result.edge_count)"
Write-Output "Output: $([string]$OutputDir)"
