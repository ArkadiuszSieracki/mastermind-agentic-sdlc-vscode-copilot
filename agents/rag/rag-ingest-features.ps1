Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Add-FeatureNodes {
    <#
    .SYNOPSIS
    Ingest BDD feature files into RAG graph as nodes and edges.
    
    .DESCRIPTION
    Traverses configured feature roots, creates feature nodes and feature_summary nodes, and links them to domains.
    
    .PARAMETER State
    The RAG state object with nodes, edges, nodeMap.
    
    .PARAMETER ResolvedRoot
    The root directory path for the repository.
    #>
    param(
        [object]$State,
        [string]$ResolvedRoot
    )

    if (-not $State -or -not $State.nodes) {
        Write-Warning 'Add-FeatureNodes: State object is null or invalid.'
        return
    }

    $featureRoots = @(Get-ConfiguredFeatureRoots -ResolvedRoot $ResolvedRoot)

    foreach ($featureRoot in $featureRoots) {
        $rootPath = Join-Path $ResolvedRoot $featureRoot
        if (-not (Test-Path $rootPath)) { continue }

        $files = Get-ChildItem -Path $rootPath -Filter '*.feature' -Recurse -ErrorAction SilentlyContinue
        if (-not $files) { continue }

        foreach ($file in @($files)) {
            try {
                $relPath = $file.FullName.Substring($ResolvedRoot.Length).TrimStart('\', '/')
                $relPath = $relPath -replace '\\', '/'
                
                # Extract domain from path
                $domain = Get-FeatureDomainFromRelativePath -Path $relPath -ResolvedRoot $ResolvedRoot
                
                # Read content
                $content = @(Get-Content -Path $file.FullName -ErrorAction SilentlyContinue)
                if ($content.Count -eq 0) { continue }

                # Parse feature metadata
                $featureTitle = ''
                $scenarios = @()
                $scenarioNames = @()
                
                foreach ($line in $content) {
                    if ($line -match '^Feature:\s*(.+)$') {
                        $featureTitle = $Matches[1].Trim()
                    }
                    if ($line -match '^\s*Scenario:\s*(.+)$') {
                        $scenarios += $line
                        $scenarioNames += $Matches[1].Trim()
                    }
                }

                if ([string]::IsNullOrWhiteSpace($featureTitle)) {
                    $featureTitle = "Feature: $($file.BaseName)"
                }

                # Compute file hash for freshness tracking
                $fileHash = (Get-FileHash -Path $file.FullName -Algorithm SHA256 -ErrorAction SilentlyContinue).Hash
                if (-not $fileHash) { $fileHash = [string]::Empty }

                # Create feature node
                $featureNodeId = "feature:$relPath"
                $featureNode = New-Node -Id $featureNodeId -Type 'feature' -Title $featureTitle `
                    -Text "file=$relPath; count=$($scenarios.Count)" `
                    -Domain $domain -Path $relPath -Tags @('bdd', 'feature') `
                    -Metadata @{ 
                        scenario_count = [int]$scenarios.Count
                        file_hash = $fileHash
                        scenario_names = @($scenarioNames)
                    }
                Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node $featureNode

                # Create top 3 scenarios as summary
                $topScenarios = @($scenarioNames | Select-Object -First 3) -join ' | '
                $summaryId = "summary:feature:$relPath"
                $summaryNode = New-Node -Id $summaryId -Type 'feature_summary' `
                    -Title "BDD: $featureTitle" `
                    -Text "scenarios=$($scenarios.Count); top=$topScenarios" `
                    -Domain $domain -Path $relPath -Tags @('bdd', 'summary', 'feature') `
                    -Metadata @{ 
                        scenario_count = [int]$scenarios.Count
                        top_scenarios = @($scenarioNames | Select-Object -First 3)
                    }
                Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node $summaryNode

                # Link feature to summary
                Add-Edge -EdgeList $State.edges -From $featureNodeId -Relation 'has_summary' -To $summaryId

                # Link feature to domain
                $domainId = "domain:$domain"
                Add-Edge -EdgeList $State.edges -From $featureNodeId -Relation 'belongs_to_domain' -To $domainId

                # Extract capabilities from feature content
                $featureText = $content -join ' '
                $capabilities = Get-CapabilitiesFromText -Text $featureText
                foreach ($cap in $capabilities) {
                    $capId = "capability:${domain}:$cap"
                    Add-Edge -EdgeList $State.edges -From $summaryId -Relation 'supports_capability' -To $capId `
                        -Metadata @{ capability = $cap; domain = $domain }
                }
            }
            catch {
                Write-Warning "Error processing feature file '$($file.FullName)': $_"
            }
        }
    }
}

function Get-FeatureDomainFromRelativePath {
    <#
    .SYNOPSIS
    Extract domain from relative file path.
    
    .PARAMETER Path
    The relative file path.
    
    .RETURNS
    Domain name (e.g., 'training', 'wizard', 'layout').
    #>
    param([string]$Path)

    return (Get-DomainFromRelativePath -RelativePath $Path -ResolvedRoot $ResolvedRoot)
}

# Export functions

