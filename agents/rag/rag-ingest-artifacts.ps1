Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Add-FeatureNodes {
    param(
        [object]$State,
        [string]$ResolvedRoot
    )

    $featureDirs = @(Get-ConfiguredFeatureRoots -ResolvedRoot $ResolvedRoot)

    foreach ($dir in $featureDirs) {
        $absoluteDir = Join-Path $ResolvedRoot $dir
        if (-not (Test-Path $absoluteDir)) { continue }

        foreach ($featureFile in (Get-ChildItem -Path $absoluteDir -Filter '*.feature' -Recurse -File -ErrorAction SilentlyContinue)) {
            $relative = To-RelativePath -Root $ResolvedRoot -Path $featureFile.FullName
            $domain = Get-DomainFromRelativePath -RelativePath $relative -ResolvedRoot $ResolvedRoot
            $name = [System.IO.Path]::GetFileNameWithoutExtension($featureFile.Name)
            $fileHash = Get-FileContentHash -Path $featureFile.FullName
            $content = @(Get-Content -Path $featureFile.FullName -ErrorAction SilentlyContinue)
            $scenarios = @($content | Where-Object { $_ -match '^\s*Scenario' })
            $featureLine = ($content | Where-Object { $_ -match '^Feature:' } | Select-Object -First 1) -replace 'Feature:\s*', ''
            $nodeText = "scenarios=$($scenarios.Count); feature=$featureLine"

            $featureNode = New-Node -Id "feature:$relative" -Type 'feature' -Title $name -Text $nodeText -Domain $domain -Path $relative -Tags @('feature', 'bdd') -Metadata @{ hash = $fileHash; scenario_count = $scenarios.Count }
            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node $featureNode

            $domainId = "domain:$domain"
            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $domainId -Type 'domain' -Title $domain -Text 'Domain node' -Domain $domain)
            Add-Edge -EdgeList $State.edges -From $featureNode.id -Relation 'belongs_to_domain' -To $domainId

            # Connect feature files with local step definitions to improve retrieval.
            $frontendSourceRoot = Get-ConfiguredFrontendSourceRoot -ResolvedRoot $ResolvedRoot
            if ((Test-RelativePathStartsWithSegment -RelativePath $relative -Prefix $frontendSourceRoot) -and $relative.Contains('/tests/')) {
                $stepsRoot = Join-Path $ResolvedRoot (Get-ConfiguredFrontendStepsRoot -ResolvedRoot $ResolvedRoot -Domain $domain)
                if (Test-Path $stepsRoot) {
                    $stepFiles = Get-ChildItem -Path $stepsRoot -File -Recurse -ErrorAction SilentlyContinue | Where-Object { @('.ts', '.tsx', '.js', '.jsx') -contains $_.Extension.ToLowerInvariant() }
                    foreach ($stepFile in $stepFiles) {
                        $stepRelative = To-RelativePath -Root $ResolvedRoot -Path $stepFile.FullName
                        $stepHash = Get-FileContentHash -Path $stepFile.FullName
                        $stepNodeId = "file:$stepRelative"
                        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $stepNodeId -Type 'code_file' -Title $stepRelative -Text 'step definition' -Domain $domain -Path $stepRelative -Tags @('code', 'step') -Metadata @{ hash = $stepHash; extension = $stepFile.Extension })
                        Add-Edge -EdgeList $State.edges -From $featureNode.id -Relation 'implemented_by_step' -To $stepNodeId
                    }
                }
            }
        }
    }
}

function Add-CodeNodes {
    param(
        [object]$State,
        [string]$ResolvedRoot,
        [int]$MaxCodeFiles
    )

    $roots = @(Get-ConfiguredCodeRoots -ResolvedRoot $ResolvedRoot)
    $extensions = @('.ts', '.tsx', '.js', '.jsx', '.cs', '.py')
    $allCodeFiles = New-Object System.Collections.Generic.List[object]

    foreach ($codeRoot in $roots) {
        $absoluteCodeRoot = Resolve-AbsolutePath -BaseRoot $ResolvedRoot -Path $codeRoot
        if (-not (Test-Path $absoluteCodeRoot)) { continue }

        $files = Get-ChildItem -Path $absoluteCodeRoot -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object {
                $relative = To-RelativePath -Root $ResolvedRoot -Path $_.FullName
                $relativeLower = $relative.ToLowerInvariant()
                if ($extensions -notcontains $_.Extension.ToLowerInvariant()) { return $false }
                if ($relativeLower -match '/(obj|bin|node_modules|dist|build|coverage)/') { return $false }
                if ($relativeLower -match '/migrations/.*\.designer\.cs$') { return $false }
                if ($relativeLower -match '\.(assemblyinfo|assemblyattributes|globalusings\.g)\.cs$') { return $false }
                return $true
            }

        foreach ($file in $files) {
            $allCodeFiles.Add($file)
        }
    }

    $selected = $allCodeFiles | Sort-Object FullName | Select-Object -First $MaxCodeFiles
    foreach ($file in $selected) {
        $relative = To-RelativePath -Root $ResolvedRoot -Path $file.FullName
        $domain = Get-DomainFromRelativePath -RelativePath $relative -ResolvedRoot $ResolvedRoot
        $lines = Get-PhysicalLineCount -Path $file.FullName
        $fileHash = Get-FileContentHash -Path $file.FullName

        $fileNode = New-Node -Id "file:$relative" -Type 'code_file' -Title $relative -Text "ext=$($file.Extension) lines=$lines" -Domain $domain -Path $relative -Tags @('code', $file.Extension.TrimStart('.')) -Metadata @{ lines = $lines; extension = $file.Extension; hash = $fileHash }
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node $fileNode

        $domainId = "domain:$domain"
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $domainId -Type 'domain' -Title $domain -Text 'Domain node' -Domain $domain)
        Add-Edge -EdgeList $State.edges -From $fileNode.id -Relation 'belongs_to_domain' -To $domainId
    }
}

function Add-DecisionNodes {
    param(
        [object]$State,
        [string]$DecisionsRoot,
        [string]$ResolvedRoot
    )

    if (-not (Test-Path $DecisionsRoot)) {
        return
    }

    function Normalize-DecisionKey {
        param([string]$Value)

        if ([string]::IsNullOrWhiteSpace($Value)) {
            return ''
        }

        $normalized = $Value.Trim().ToLowerInvariant()
        $normalized = $normalized -replace '^decision:', ''
        $normalized = $normalized -replace '[^a-z0-9\-_]+', '-'
        $normalized = $normalized -replace '-{2,}', '-'
        return $normalized.Trim('-')
    }

    function Get-DecisionPropertyValue {
        param(
            [object]$Decision,
            [string]$Name
        )

        if ($null -eq $Decision -or [string]::IsNullOrWhiteSpace($Name)) {
            return $null
        }

        $property = $Decision.PSObject.Properties[$Name]
        if ($null -eq $property) {
            return $null
        }

        return $property.Value
    }

    $files = Get-ChildItem -Path $DecisionsRoot -File -Filter '*.json' -ErrorAction SilentlyContinue
    foreach ($decisionFile in $files) {
        try { $decision = Get-Content -Path $decisionFile.FullName -Raw | ConvertFrom-Json } catch { continue }

        $decisionIdValue = Get-DecisionPropertyValue -Decision $decision -Name 'id'
        $titleValue = Get-DecisionPropertyValue -Decision $decision -Name 'title'
        $summaryValue = Get-DecisionPropertyValue -Decision $decision -Name 'summary'
        $domainValue = Get-DecisionPropertyValue -Decision $decision -Name 'domain'
        $statusValue = Get-DecisionPropertyValue -Decision $decision -Name 'status'
        $dateValue = Get-DecisionPropertyValue -Decision $decision -Name 'date'
        $tagsValue = Get-DecisionPropertyValue -Decision $decision -Name 'tags'
        $categoryValue = Get-DecisionPropertyValue -Decision $decision -Name 'category'
        $userStoriesValue = Get-DecisionPropertyValue -Decision $decision -Name 'user_stories'
        $techFeaturesValue = Get-DecisionPropertyValue -Decision $decision -Name 'tech_features'
        $featuresValue = Get-DecisionPropertyValue -Decision $decision -Name 'features'
        $filesValue = Get-DecisionPropertyValue -Decision $decision -Name 'files'
        $supersedesValue = Get-DecisionPropertyValue -Decision $decision -Name 'supersedes'
        $dependsOnValue = Get-DecisionPropertyValue -Decision $decision -Name 'depends_on'
        $alternativeToValue = Get-DecisionPropertyValue -Decision $decision -Name 'alternative_to'
        $revisionsValue = Get-DecisionPropertyValue -Decision $decision -Name 'revisions'

        $decisionId = if ($decisionIdValue) { [string]$decisionIdValue } else { [System.IO.Path]::GetFileNameWithoutExtension($decisionFile.Name) }
        $title = if ($titleValue) { [string]$titleValue } else { $decisionId }
        $summary = if ($summaryValue) { [string]$summaryValue } else { '' }
        $domain = if ($domainValue) { [string]$domainValue } else { 'general' }
        $relative = To-RelativePath -Root $ResolvedRoot -Path $decisionFile.FullName
        $decisionObjectHash = Get-StableObjectHash -Value $decision
        $decisionFileHash = Get-FileContentHash -Path $decisionFile.FullName
        if ([string]::IsNullOrWhiteSpace($decisionFileHash)) {
            $decisionFileHash = $decisionObjectHash
        }

        $categoryRaw = if ($categoryValue) { [string]$categoryValue } else { $domain }
        if ([string]::IsNullOrWhiteSpace($categoryRaw)) {
            $categoryRaw = 'general'
        }
        $categoryKey = Normalize-DecisionKey -Value $categoryRaw
        if ([string]::IsNullOrWhiteSpace($categoryKey)) {
            $categoryKey = 'general'
        }
        $categoryId = "category:$categoryKey"

        $tags = @('decision')
        if ($tagsValue) {
            foreach ($tag in $tagsValue) { $tags += [string]$tag }
        }

        $node = New-Node -Id "decision:$decisionId" -Type 'decision' -Title $title -Text $summary -Domain $domain -Path $relative -Tags $tags -Metadata @{
            status = if ($statusValue) { [string]$statusValue } else { '' }
            date = if ($dateValue) { [string]$dateValue } else { '' }
            category = $categoryKey
            hash = $decisionFileHash
            source_hash = $decisionObjectHash
        }
        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node $node

        Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $categoryId -Type 'category' -Title $categoryRaw -Text 'Decision category' -Domain $domain -Tags @('decision-taxonomy', 'category'))
        Add-Edge -EdgeList $State.edges -From $node.id -Relation 'belongs_to_category' -To $categoryId

        if (-not [string]::IsNullOrWhiteSpace($domain)) {
            $domainId = "domain:$domain"
            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $domainId -Type 'domain' -Title $domain -Text 'Domain node' -Domain $domain)
            Add-Edge -EdgeList $State.edges -From $node.id -Relation 'decision_for_domain' -To $domainId
        }

        foreach ($userStory in @($userStoriesValue | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })) {
            $userStoryText = [string]$userStory
            $userStoryKey = Normalize-DecisionKey -Value $userStoryText
            if ([string]::IsNullOrWhiteSpace($userStoryKey)) { continue }

            $storyNodeId = "user_story:$userStoryKey"
            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $storyNodeId -Type 'user_story' -Title $userStoryText -Text 'User story linked from decision' -Domain $domain -Tags @('decision-taxonomy', 'user-story'))
            Add-Edge -EdgeList $State.edges -From $node.id -Relation 'traces_to_story' -To $storyNodeId
            Add-Edge -EdgeList $State.edges -From $storyNodeId -Relation 'belongs_to_category' -To $categoryId
        }

        foreach ($techFeature in @($techFeaturesValue | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })) {
            $techFeatureText = [string]$techFeature
            $techFeatureKey = Normalize-DecisionKey -Value $techFeatureText
            if ([string]::IsNullOrWhiteSpace($techFeatureKey)) { continue }

            $techFeatureNodeId = "tech_feature:$techFeatureKey"
            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $techFeatureNodeId -Type 'tech_feature' -Title $techFeatureText -Text 'Technical feature linked from decision' -Domain $domain -Tags @('decision-taxonomy', 'tech-feature'))
            Add-Edge -EdgeList $State.edges -From $node.id -Relation 'supports_tech_feature' -To $techFeatureNodeId
            Add-Edge -EdgeList $State.edges -From $techFeatureNodeId -Relation 'belongs_to_category' -To $categoryId
        }

        foreach ($supersedes in @($supersedesValue | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })) {
            $targetKey = Normalize-DecisionKey -Value ([string]$supersedes)
            if ([string]::IsNullOrWhiteSpace($targetKey)) { continue }
            Add-Edge -EdgeList $State.edges -From $node.id -Relation 'supersedes' -To ("decision:$targetKey")
        }

        foreach ($dependsOn in @($dependsOnValue | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })) {
            $targetKey = Normalize-DecisionKey -Value ([string]$dependsOn)
            if ([string]::IsNullOrWhiteSpace($targetKey)) { continue }
            Add-Edge -EdgeList $State.edges -From $node.id -Relation 'depends_on' -To ("decision:$targetKey")
        }

        foreach ($alternativeTo in @($alternativeToValue | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })) {
            $targetKey = Normalize-DecisionKey -Value ([string]$alternativeTo)
            if ([string]::IsNullOrWhiteSpace($targetKey)) { continue }
            Add-Edge -EdgeList $State.edges -From $node.id -Relation 'alternative_to' -To ("decision:$targetKey")
        }

        $revisions = @()
        if ($revisionsValue) {
            $revisions = @($revisionsValue)
        }
        if ($revisions.Count -eq 0) {
            $revisions = @([PSCustomObject]@{
                    revision = 'v1'
                    changed_at = if ($dateValue) { [string]$dateValue } else { '' }
                    changed_by = 'unknown'
                    reason = 'initial'
                    summary = $summary
                    status = if ($statusValue) { [string]$statusValue } else { '' }
                })
        }

        $previousRevisionId = ''
        $revisionNumber = 0
        foreach ($revision in @($revisions)) {
            $revisionNumber += 1
            $revisionLabel = if ($null -ne $revision.PSObject.Properties['revision'] -and -not [string]::IsNullOrWhiteSpace([string]$revision.revision)) { [string]$revision.revision } else { "v$revisionNumber" }
            $revisionNodeId = "decision_revision:${decisionId}:$revisionLabel"
            $revisionSummary = if ($null -ne $revision.PSObject.Properties['summary'] -and -not [string]::IsNullOrWhiteSpace([string]$revision.summary)) { [string]$revision.summary } else { $summary }
            $revisionReason = if ($null -ne $revision.PSObject.Properties['reason'] -and -not [string]::IsNullOrWhiteSpace([string]$revision.reason)) { [string]$revision.reason } else { '' }
            $revisionChangedAt = if ($null -ne $revision.PSObject.Properties['changed_at'] -and -not [string]::IsNullOrWhiteSpace([string]$revision.changed_at)) { [string]$revision.changed_at } else { '' }
            $revisionChangedBy = if ($null -ne $revision.PSObject.Properties['changed_by'] -and -not [string]::IsNullOrWhiteSpace([string]$revision.changed_by)) { [string]$revision.changed_by } else { '' }
            $revisionStatus = if ($null -ne $revision.PSObject.Properties['status'] -and -not [string]::IsNullOrWhiteSpace([string]$revision.status)) { [string]$revision.status } else { if ($statusValue) { [string]$statusValue } else { '' } }

            $revisionNode = New-Node -Id $revisionNodeId -Type 'decision_revision' -Title "$title ($revisionLabel)" -Text $revisionSummary -Domain $domain -Path $relative -Tags @('decision', 'decision-taxonomy', 'revision') -Metadata @{
                revision = $revisionLabel
                changed_at = $revisionChangedAt
                changed_by = $revisionChangedBy
                reason = $revisionReason
                status = $revisionStatus
                hash = $decisionFileHash
                revision_hash = Get-StableObjectHash -Value $revision
            }
            Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node $revisionNode
            Add-Edge -EdgeList $State.edges -From $node.id -Relation 'has_revision' -To $revisionNodeId

            if (-not [string]::IsNullOrWhiteSpace($previousRevisionId)) {
                Add-Edge -EdgeList $State.edges -From $revisionNodeId -Relation 'supersedes_revision' -To $previousRevisionId
            }

            $previousRevisionId = $revisionNodeId
        }

        if ($featuresValue) {
            foreach ($feature in $featuresValue) {
                $featureId = "feature:$feature"
                if (-not $State.nodeMap.ContainsKey($featureId)) {
                    $featureAbsolute = Join-Path $ResolvedRoot $feature
                    $featureHash = Get-FileContentHash -Path $featureAbsolute
                    Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $featureId -Type 'feature' -Title $feature -Text 'Feature reference from decision' -Domain $domain -Path $feature -Tags @('feature', 'decision-ref') -Metadata @{ hash = $featureHash })
                }

                Add-Edge -EdgeList $State.edges -From $node.id -Relation 'relates_to_feature' -To $featureId

                $featureTitle = [string]$feature
                $techFeatureKey = Normalize-DecisionKey -Value $featureTitle
                if (-not [string]::IsNullOrWhiteSpace($techFeatureKey)) {
                    $techFeatureNodeId = "tech_feature:$techFeatureKey"
                    Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $techFeatureNodeId -Type 'tech_feature' -Title $featureTitle -Text 'Tech feature inferred from decision feature reference' -Domain $domain -Tags @('decision-taxonomy', 'tech-feature'))
                    Add-Edge -EdgeList $State.edges -From $node.id -Relation 'supports_tech_feature' -To $techFeatureNodeId
                    Add-Edge -EdgeList $State.edges -From $techFeatureNodeId -Relation 'belongs_to_category' -To $categoryId
                }
            }
        }

        if ($filesValue) {
            foreach ($file in $filesValue) {
                $fileId = "file:$file"
                if (-not $State.nodeMap.ContainsKey($fileId)) {
                    $fileAbsolute = Join-Path $ResolvedRoot $file
                    $fileHash = Get-FileContentHash -Path $fileAbsolute
                    Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $fileId -Type 'code_file' -Title $file -Text 'Code reference from decision' -Domain $domain -Path $file -Tags @('code', 'decision-ref') -Metadata @{ hash = $fileHash })
                }

                Add-Edge -EdgeList $State.edges -From $node.id -Relation 'relates_to_file' -To $fileId
            }
        }
    }
}
