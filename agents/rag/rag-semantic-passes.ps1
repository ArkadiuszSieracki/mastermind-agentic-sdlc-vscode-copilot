Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Resolve-AbsolutePathIfExists {
    param(
        [string]$ResolvedRoot,
        [string]$RelativePath
    )

    if ([string]::IsNullOrWhiteSpace($RelativePath)) { return $null }
    $absolute = Join-Path $ResolvedRoot $RelativePath
    if (-not (Test-Path $absolute)) { return $null }
    return $absolute
}

function Add-CapabilityLinks {
    param(
        [object]$State,
        [string]$Domain,
        [string]$SourceId,
        [string[]]$Capabilities,
        [string]$Relation
    )

    foreach ($capability in $Capabilities) {
        Ensure-CapabilityAndLink -State $State -Domain $Domain -SourceId $SourceId -Capability $capability -Relation $Relation
    }
}

function Add-CodeSummaryNode {
    param(
        [object]$State,
        [object]$CodeNode,
        [object]$Data
    )

    $summaryId = "summary:file:$($CodeNode.path)"
    $summaryNode = New-Node -Id $summaryId -Type 'file_summary' -Title $CodeNode.title -Text $Data.summary -Domain $CodeNode.domain -Path $CodeNode.path -Tags @('summary', 'code')
    Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node $summaryNode
    Add-Edge -EdgeList $State.edges -From $CodeNode.id -Relation 'has_summary' -To $summaryId
    return $summaryId
}

function Build-FeatureSummaryText {
    param([string[]]$Content)

    $scenarios = @($Content | Where-Object { $_ -match '^\s*Scenario' })
    $topScenarios = ($scenarios | Select-Object -First 6) -join ' | '
    $featureTitle = ($Content | Where-Object { $_ -match '^Feature:' } | Select-Object -First 1) -replace 'Feature:\s*', ''
    return "feature=$featureTitle; scenarios=$($scenarios.Count); top=$topScenarios"
}

function Add-FeatureSummaryNode {
    param(
        [object]$State,
        [object]$FeatureNode,
        [string]$SummaryText
    )

    $summaryId = "summary:feature:$($FeatureNode.path)"
    $summaryNode = New-Node -Id $summaryId -Type 'feature_summary' -Title $FeatureNode.title -Text $SummaryText -Domain $FeatureNode.domain -Path $FeatureNode.path -Tags @('summary', 'feature')
    Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node $summaryNode
    Add-Edge -EdgeList $State.edges -From $FeatureNode.id -Relation 'has_summary' -To $summaryId
    return $summaryId
}

function Add-CodeSemanticPass {
    param(
        [object]$State,
        [string]$ResolvedRoot
    )

    $codeNodes = $State.nodes | Where-Object { $_.type -eq 'code_file' }
    foreach ($codeNode in $codeNodes) {
        $absolute = Resolve-AbsolutePathIfExists -ResolvedRoot $ResolvedRoot -RelativePath $codeNode.path
        if (-not $absolute) { continue }
        $data = Get-FileSummaryData -AbsolutePath $absolute
        $summaryId = Add-CodeSummaryNode -State $State -CodeNode $codeNode -Data $data
        Add-CapabilityLinks -State $State -Domain $codeNode.domain -SourceId $summaryId -Capabilities $data.capabilities -Relation 'supports_capability'
    }
}

function Add-FeatureSemanticPass {
    param(
        [object]$State,
        [string]$ResolvedRoot
    )

    $featureNodes = $State.nodes | Where-Object { $_.type -eq 'feature' }
    foreach ($featureNode in $featureNodes) {
        $absolute = Resolve-AbsolutePathIfExists -ResolvedRoot $ResolvedRoot -RelativePath $featureNode.path
        if (-not $absolute) { continue }
        $content = @(Get-Content -Path $absolute -ErrorAction SilentlyContinue)
        $summaryText = Build-FeatureSummaryText -Content $content
        $featureSummaryId = Add-FeatureSummaryNode -State $State -FeatureNode $featureNode -SummaryText $summaryText
        $capabilities = Get-CapabilitiesFromText -Text (($content | Select-Object -First 80) -join ' ')
        Add-CapabilityLinks -State $State -Domain $featureNode.domain -SourceId $featureSummaryId -Capabilities $capabilities -Relation 'validates_capability'
    }
}

function Add-DecisionSemanticPass {
    param([object]$State)

    $decisionNodes = $State.nodes | Where-Object { $_.type -eq 'decision' }
    foreach ($decisionNode in $decisionNodes) {
        $text = @($decisionNode.title, $decisionNode.text, ($decisionNode.tags -join ' ')) -join ' '
        foreach ($capability in (Get-CapabilitiesFromText -Text $text)) {
            Ensure-CapabilityAndLink -State $State -Domain $decisionNode.domain -SourceId $decisionNode.id -Capability $capability -Relation 'shapes_capability'
        }
    }
}