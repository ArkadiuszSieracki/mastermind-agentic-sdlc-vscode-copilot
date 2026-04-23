Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'workflow-preflight.test-support.ps1')
. (Join-Path $PSScriptRoot 'workflow-preflight-bdd-suite.ps1')
. (Join-Path $PSScriptRoot 'workflow-preflight-frontend-suite.ps1')
. (Join-Path $PSScriptRoot 'workflow-preflight-fsm-qa-suite.ps1')
. (Join-Path $PSScriptRoot 'workflow-preflight-fsm-powershell-suite.ps1')
. (Join-Path $PSScriptRoot 'workflow-preflight-tech-suite.ps1')