Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $scriptDir 'incremental/rag-incremental-core.ps1')
. (Join-Path $scriptDir 'incremental/rag-incremental-engine.ps1')
. (Join-Path $scriptDir 'incremental/rag-incremental-selective.ps1')
