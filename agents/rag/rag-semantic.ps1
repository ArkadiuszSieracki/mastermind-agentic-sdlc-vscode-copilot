Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$semanticModuleFiles = @(
    'rag-semantic-capability.ps1',
    'rag-semantic-summary.ps1',
    'rag-semantic-passes.ps1',
    'rag-ingest-features.ps1'
)

foreach ($semanticModuleFile in $semanticModuleFiles) {
    $modulePath = Join-Path $PSScriptRoot $semanticModuleFile
    if (Test-Path $modulePath) {
        . $modulePath
    }
}

function Add-SemanticNodes {
    param(
        [object]$State,
        [string]$ResolvedRoot
    )

    Add-CodeSemanticPass -State $State -ResolvedRoot $ResolvedRoot
    Add-FeatureSemanticPass -State $State -ResolvedRoot $ResolvedRoot
    Add-DecisionSemanticPass -State $State
    Add-FeatureNodes -State $State -ResolvedRoot $ResolvedRoot
}
