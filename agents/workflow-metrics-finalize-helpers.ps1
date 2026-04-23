Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function ConvertFrom-WorkflowStrictJsonCore {
    param(
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        [object]$RawOutput,
        [Parameter(Mandatory = $true)]
        [string]$SourceName
    )

    $lines = @()
    foreach ($line in @($RawOutput)) {
        if ($null -eq $line) { continue }
        $text = [string]$line
        if (-not [string]::IsNullOrWhiteSpace($text)) {
            $lines += $text
        }
    }

    if ($lines.Count -le 0) {
        throw ("Workflow finalize blocked: {0} did not return JSON output." -f $SourceName)
    }

    $payload = ($lines -join [Environment]::NewLine).Trim()
    if ([string]::IsNullOrWhiteSpace($payload)) {
        throw ("Workflow finalize blocked: {0} returned empty JSON output." -f $SourceName)
    }

    try {
        return ($payload | ConvertFrom-Json -ErrorAction Stop)
    }
    catch {
        throw ("Workflow finalize blocked: {0} returned invalid JSON output. {1}" -f $SourceName, $_.Exception.Message)
    }
}

function Invoke-WorkflowFinalizeCore {
    param(
        [hashtable]$Config,
        [string]$ResolvedRoot,
        [string]$ResolvedOutputMode,
        [AllowNull()]
        $TranscriptHandle,
        [string[]]$CsvLines,
        [string[]]$SummaryCsvLines
    )

    $docsResult = $null
    $effectiveAdditionalRagChangedPaths = New-Object System.Collections.Generic.List[string]

    $resolvedRagValidatorScriptPath = [string]$Config.RagValidatorScriptPath
    if (-not [string]::IsNullOrWhiteSpace($resolvedRagValidatorScriptPath)) {
        if ([System.IO.Path]::IsPathRooted($resolvedRagValidatorScriptPath)) {
            $resolvedRagValidatorScriptPath = [System.IO.Path]::GetFullPath($resolvedRagValidatorScriptPath)
        }
        else {
            $projectRootForResolution = [string]$ResolvedRoot
            if ([string]::IsNullOrWhiteSpace($projectRootForResolution)) {
                try {
                    $projectRootForResolution = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
                }
                catch {
                    $projectRootForResolution = ''
                }
            }

            if (-not [string]::IsNullOrWhiteSpace($projectRootForResolution)) {
                $resolvedRagValidatorScriptPath = [System.IO.Path]::GetFullPath((Join-Path $projectRootForResolution $resolvedRagValidatorScriptPath))
            }
            else {
                $resolvedRagValidatorScriptPath = [System.IO.Path]::GetFullPath($resolvedRagValidatorScriptPath)
            }
        }
    }

    Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message ("START finalize iteration={0} domain={1} output_mode={2}" -f $Config.IterationId, $Config.Domain, $ResolvedOutputMode)
    Write-WorkflowDiagnostic -Message "Workflow finalize start: iteration=$($Config.IterationId), refresh_rag=$([bool]$Config.RefreshRag), generate_docs=$([bool]$Config.GenerateUserDocumentation), generate_wiki=$([bool]$Config.GenerateWikiExport)" -OutputMode $ResolvedOutputMode

    try {
        Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'rag-quality-guard start'
        . (Join-Path $PSScriptRoot 'rag/rag-quality-guard.ps1')
        $_paths = Get-ArtifactPaths -ProjectRoot $ResolvedRoot
        $qualityGuard = Test-RagQualityGuard -TrendHistoryPath $_paths['rag_trend_history'] -FailOnConsecutiveBlock $true -OutputMode $ResolvedOutputMode
        Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message ("rag-quality-guard end: status={0}" -f $qualityGuard.status)

        if (-not $qualityGuard.passed) {
            throw ("Workflow finalize blocked by RAG quality guard: {0}. Recommendation: {1}" -f $qualityGuard.message, $qualityGuard.recommendation)
        }

        if ($Config.GenerateUserDocumentation) {
            Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'docs start'
            if (-not (Test-Path $Config.UserDocumentationScriptPath)) {
                throw "User documentation script not found: $($Config.UserDocumentationScriptPath)"
            }

            Write-WorkflowDiagnostic -Message "Workflow finalize docs generation start: output_dir=$($Config.UserDocumentationOutputDir)" -OutputMode $ResolvedOutputMode
            $docsResultRaw = & $Config.UserDocumentationScriptPath -IterationId $Config.IterationId -Date $Config.Date -Domain $Config.Domain -SummaryLogPath $Config.SummaryLogPath -MetricsLogPath $Config.LogPath -OutputDir $Config.UserDocumentationOutputDir -EmitJson
            $docsResult = ConvertFrom-WorkflowStrictJsonCore -RawOutput $docsResultRaw -SourceName $Config.UserDocumentationScriptPath

            if ($Config.EnforceUserDocumentationGenerated) {
                $requiredPaths = @([string]$docsResult.iteration_index, [string]$docsResult.user_guide, [string]$docsResult.use_cases, [string]$docsResult.operations, [string]$docsResult.workflow_phases)
                if (-not [string]::IsNullOrWhiteSpace([string]$docsResult.user_guide_pl) -and -not [string]::IsNullOrWhiteSpace([string]$docsResult.user_guide_en)) {
                    $requiredPaths += @([string]$docsResult.iteration_index_pl, [string]$docsResult.user_guide_pl, [string]$docsResult.use_cases_pl, [string]$docsResult.operations_pl, [string]$docsResult.workflow_phases_pl, [string]$docsResult.iteration_index_en, [string]$docsResult.user_guide_en, [string]$docsResult.use_cases_en, [string]$docsResult.operations_en, [string]$docsResult.workflow_phases_en)
                }

                $missing = @($requiredPaths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and -not (Test-Path $_) })
                if ($missing.Count -gt 0) {
                    throw 'Workflow finalize blocked: user documentation markdown files were not generated.'
                }
            }
            Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'docs end'
        }

        if ($Config.GenerateWikiExport) {
            Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'wiki start'
            if (-not (Test-Path $Config.WikiExportScriptPath)) {
                throw "Wiki export script not found: $($Config.WikiExportScriptPath)"
            }

            $wikiDocsRoot = $Config.UserDocumentationOutputDir
            if ($Config.GenerateUserDocumentation -and $null -ne $docsResult -and -not [string]::IsNullOrWhiteSpace([string]$docsResult.docs_root_pl)) {
                $wikiDocsRoot = [string]$docsResult.docs_root_pl
            }

            Write-WorkflowDiagnostic -Message "Workflow finalize wiki export start: docs_root=$wikiDocsRoot" -OutputMode $ResolvedOutputMode
            $wikiResultRaw = & $Config.WikiExportScriptPath -DocsRoot $wikiDocsRoot -OutputDir $Config.WikiExportOutputDir -Domain $Config.Domain -IterationId $Config.IterationId -EmitJson
            $wikiResult = ConvertFrom-WorkflowStrictJsonCore -RawOutput $wikiResultRaw -SourceName $Config.WikiExportScriptPath
            if ($Config.EnforceWikiExportGenerated) {
                $requiredWikiPaths = @([string]$wikiResult.home, [string]$wikiResult.confluence_import)
                $missingWiki = @($requiredWikiPaths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and -not (Test-Path $_) })
                if ($missingWiki.Count -gt 0) {
                    throw 'Workflow finalize blocked: wiki export markdown pack was not generated.'
                }
            }
            Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'wiki end'
        }

        foreach ($path in @($Config.AdditionalRagChangedPaths)) {
            if (-not [string]::IsNullOrWhiteSpace($path)) { $effectiveAdditionalRagChangedPaths.Add($path) }
        }

        if ($Config.AutoIngestRepeatedFrictionDecision) {
            $frictionTrigger = Get-RepeatedFrictionTrigger -SummaryLogPath $Config.SummaryLogPath -Domain $Config.Domain -MainFrictionDriver $Config.MainFrictionDriver -NextImprovement $Config.NextImprovement -LookbackIterations $Config.FrictionLookbackIterations -MinOccurrences $Config.FrictionMinOccurrences -ExtendedAnalysisMinOccurrences $Config.FrictionExtendedAnalysisMinOccurrences -ExcludedFrictionDrivers $Config.ExcludedFrictionDriversForAutoIngest -RequireKnownSolution $Config.RequireKnownSolutionForAutoIngest -UnresolvedImprovementMarkers $Config.UnresolvedImprovementMarkersForAutoIngest
            if ($frictionTrigger.should_trigger) {
                $extendedAnalysis = ''
                if ($frictionTrigger.requires_extended_analysis) {
                    $extendedAnalysis = Build-ExtendedFrictionAnalysis -MatchingRows @($frictionTrigger.matching_rows) -MainFrictionDriver $Config.MainFrictionDriver -Domain $Config.Domain -NextImprovement $Config.NextImprovement
                }

                $decision = Invoke-RepeatedFrictionDecisionTrigger -ProjectRoot '.' -DecisionIngestScriptPath $Config.RagDecisionIngestScriptPath -RagOutputDir $Config.RagOutputDir -Domain $Config.Domain -MainFrictionDriver $Config.MainFrictionDriver -NextImprovement $Config.NextImprovement -IterationId $Config.IterationId -Date $Config.Date -Occurrences $frictionTrigger.occurrences -ExtendedAnalysis $extendedAnalysis
                if (-not [string]::IsNullOrWhiteSpace([string]$decision.decision_path)) {
                    $effectiveAdditionalRagChangedPaths.Add([string]$decision.decision_path)
                }
                Write-WorkflowInfo -Message "Auto decision ingest: PASS ($($decision.decision_id), occurrences=$($frictionTrigger.occurrences))" -OutputMode $ResolvedOutputMode
            }
        }

        Write-WorkflowDiagnostic -Message "Workflow finalize RAG refresh start: output_dir=$($Config.RagOutputDir), validate_after_refresh=$([bool]$Config.ValidateRagAfterRefresh)" -OutputMode $ResolvedOutputMode
        Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'rag refresh start'
        Invoke-RagRefreshValidation -RagBuildScriptPath $Config.RagBuildScriptPath -RagOutputDir $Config.RagOutputDir -ValidateRagAfterRefresh $Config.ValidateRagAfterRefresh -RagValidatorScriptPath $resolvedRagValidatorScriptPath -IterationId $Config.IterationId -IncludeGitChangedPaths $Config.IncludeGitChangedPathsInRagRefresh -AdditionalChangedPaths @($effectiveAdditionalRagChangedPaths.ToArray()) -EnforceKnowledgeCoverage $Config.EnforceRagKnowledgeCoverage -OutputMode $ResolvedOutputMode
        Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'rag refresh end'

        Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'strict validate start'
        if (-not (Test-Path -Path $resolvedRagValidatorScriptPath)) {
            if ([bool]$Config.ValidateRagAfterRefresh) {
                throw "RAG validator script not found: $resolvedRagValidatorScriptPath"
            }

            Write-WorkflowDiagnostic -Message "Workflow finalize strict RAG validation skipped: validator script not found and validate_after_refresh=false" -OutputMode $ResolvedOutputMode
            Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'strict validate skipped'
        }
        else {
            Write-WorkflowDiagnostic -Message "Workflow finalize strict RAG validation start: rag_dir=$($Config.RagOutputDir), fail_on_stale=true" -OutputMode $ResolvedOutputMode
            & $resolvedRagValidatorScriptPath -ProjectRoot '.' -RagDir $Config.RagOutputDir -FailOnPathLikeDomain -FailOnStale | Out-Null
            Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'strict validate end'
        }

        if ($Config.EnforceRagWorkflowPhaseCoverage) {
            Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'phase gate start'
            Write-WorkflowDiagnostic -Message "Workflow finalize phase coverage gate start: telemetry=$($Config.QueryTelemetryPath)" -OutputMode $ResolvedOutputMode
            Invoke-RagPhaseCoverageGate -QueryTelemetryPath $Config.QueryTelemetryPath -Date $Config.Date -RequiredPhases $Config.RequiredRagWorkflowPhases
            Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'phase gate end'
        }

        if ($Config.RunSkillPreflightGate) {
            Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'skill gate start'
            if (-not (Test-Path $Config.SkillPreflightGateScriptPath)) {
                throw "Skill preflight gate script not found: $($Config.SkillPreflightGateScriptPath)"
            }

            Write-WorkflowDiagnostic -Message "Workflow finalize skill/preflight gate start: log_path=$($Config.SkillPreflightGateLogPath)" -OutputMode $ResolvedOutputMode
            $gateRaw = & $Config.SkillPreflightGateScriptPath -IterationId $Config.IterationId -Date $Config.Date -Domain $Config.Domain -MainFrictionDriver $Config.MainFrictionDriver -NextImprovement $Config.NextImprovement -ReworkLoops $Config.MetricData.ReworkLoops -FailedValidations $Config.MetricData.FailedValidations -BlockedTasks $Config.MetricData.BlockedTasks -SkillsRejectedTotal $Config.MetricData.SkillsRejectedTotal -PreflightChecksPassed $Config.MetricData.PreflightChecksPassed -PreflightChecksTotal $Config.MetricData.PreflightChecksTotal -SummaryLogPath $Config.SummaryLogPath -LogPath $Config.SkillPreflightGateLogPath -TouchedPaths @((Get-RagFinalizationChangedPaths -ResolvedRoot $ResolvedRoot -IncludeGitChangedPaths $Config.IncludeGitChangedPathsInRagRefresh -AdditionalChangedPaths @($effectiveAdditionalRagChangedPaths.ToArray()))) -SkillsUsageMap ([string]$Config.MetricData.SkillsUsageMap) -EmitJson
            $gateResult = ConvertFrom-WorkflowStrictJsonCore -RawOutput $gateRaw -SourceName $Config.SkillPreflightGateScriptPath

            Write-WorkflowInfo -Message ("Skill/preflight gate: {0} | action={1} | confidence={2}" -f $gateResult.gate_status, $gateResult.next_action, $gateResult.confidence) -OutputMode $ResolvedOutputMode
            if ($Config.EnforceSkillPreflightGate -and [string]$gateResult.gate_status -eq 'warn') {
                throw ("Skill preflight gate blocked finalize for iteration '{0}'. Suggested action: {1}." -f $Config.IterationId, $gateResult.next_action)
            }
            Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'skill gate end'
        }

        Append-CsvRecord -Path $Config.LogPath -CsvLines $CsvLines
        Append-CsvRecord -Path $Config.SummaryLogPath -CsvLines $SummaryCsvLines

        $snapshotScriptConfigValue = ''
        $hasSnapshotScriptPath = (($Config -is [hashtable]) -and $Config.ContainsKey('RagTrendSnapshotScriptPath')) -or ($null -ne $Config.PSObject.Properties['RagTrendSnapshotScriptPath'])
        if ($hasSnapshotScriptPath) {
            $snapshotScriptConfigValue = [string]$Config.RagTrendSnapshotScriptPath
        }

        $snapshotScriptPath = if ([string]::IsNullOrWhiteSpace($snapshotScriptConfigValue)) {
            Join-Path $PSScriptRoot 'record-rag-trend-snapshot.ps1'
        }
        else {
            $snapshotScriptConfigValue
        }
        $usesDefaultSnapshotScript = [string]::IsNullOrWhiteSpace($snapshotScriptConfigValue)

        $skipRagTrendSnapshot = $false
        $hasSkipRagTrendSnapshot = (($Config -is [hashtable]) -and $Config.ContainsKey('SkipRagTrendSnapshot')) -or ($null -ne $Config.PSObject.Properties['SkipRagTrendSnapshot'])
        if ($hasSkipRagTrendSnapshot) {
            $skipRagTrendSnapshot = [bool]$Config.SkipRagTrendSnapshot
        }

        if (-not $skipRagTrendSnapshot) {
            if (-not (Test-Path -Path $snapshotScriptPath)) {
                throw "RAG trend snapshot script not found: $snapshotScriptPath"
            }

            $resolvedRagOutputDir = if ([System.IO.Path]::IsPathRooted([string]$Config.RagOutputDir)) {
                [string]$Config.RagOutputDir
            }
            else {
                Join-Path $ResolvedRoot ([string]$Config.RagOutputDir)
            }
            $ragNodesPath = Join-Path $resolvedRagOutputDir 'nodes.jsonl'
            if ($usesDefaultSnapshotScript -and -not (Test-Path -Path $ragNodesPath)) {
                Write-WorkflowDiagnostic -Message "Workflow finalize snapshot skipped: missing nodes file at $ragNodesPath" -OutputMode $ResolvedOutputMode
                Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'snapshot skipped'
            }
            else {
                $snapshotHistoryPath = ''
                $hasSnapshotHistoryPath = (($Config -is [hashtable]) -and $Config.ContainsKey('RagTrendHistoryPath')) -or ($null -ne $Config.PSObject.Properties['RagTrendHistoryPath'])
                if ($hasSnapshotHistoryPath) {
                    $snapshotHistoryPath = [string]$Config.RagTrendHistoryPath
                }
                if ([string]::IsNullOrWhiteSpace($snapshotHistoryPath)) {
                    $artifactPathsForSnapshot = Get-ArtifactPaths -ProjectRoot $ResolvedRoot
                    if ($null -ne $artifactPathsForSnapshot -and $artifactPathsForSnapshot.ContainsKey('rag_trend_history')) {
                        $snapshotHistoryPath = [string]$artifactPathsForSnapshot['rag_trend_history']
                    }
                }

                $snapshotDays = 7
                $hasSnapshotDays = (($Config -is [hashtable]) -and $Config.ContainsKey('RagTrendSnapshotDays')) -or ($null -ne $Config.PSObject.Properties['RagTrendSnapshotDays'])
                if ($hasSnapshotDays -and $null -ne $Config.RagTrendSnapshotDays -and [int]$Config.RagTrendSnapshotDays -gt 0) {
                    $snapshotDays = [int]$Config.RagTrendSnapshotDays
                }

                Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'snapshot start'
                if ([string]::IsNullOrWhiteSpace($snapshotHistoryPath)) {
                    & $snapshotScriptPath -ProjectRoot '.' -Days $snapshotDays -SkipMaintenance -EmitJson | Out-Null
                }
                else {
                    & $snapshotScriptPath -ProjectRoot '.' -HistoryPath $snapshotHistoryPath -Days $snapshotDays -SkipMaintenance -EmitJson | Out-Null
                }
                Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'snapshot end'
            }
        }

        Write-WorkflowInfo -Message "Appended metrics row to $($Config.LogPath) and short summary to $($Config.SummaryLogPath) for iteration '$($Config.IterationId)' ." -OutputMode $ResolvedOutputMode
        Write-WorkflowInfo -Message "RAG refresh: PASS ($($Config.RagOutputDir))" -OutputMode $ResolvedOutputMode
        Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message 'SUCCESS'
    }
    catch {
        Write-WorkflowTranscriptLine -Handle $TranscriptHandle -Message ("ERROR {0}" -f (Get-WorkflowExceptionMessage -ErrorObject $_))
        if (-not (Test-WorkflowDiagnosticBundleRecorded -ErrorObject $_ -Operation 'rag-refresh')) {
            $changedPathsForBundle = @()
            try {
                $changedPathsForBundle = Get-RagFinalizationChangedPaths -ResolvedRoot $ResolvedRoot -IncludeGitChangedPaths $Config.IncludeGitChangedPathsInRagRefresh -AdditionalChangedPaths @($effectiveAdditionalRagChangedPaths.ToArray())
            }
            catch {
                $changedPathsForBundle = @($effectiveAdditionalRagChangedPaths.ToArray())
            }

            Save-WorkflowDiagnosticBundle -ProjectRoot $ResolvedRoot -Operation 'workflow-finalize' -IterationId $Config.IterationId -OutputMode $ResolvedOutputMode -ErrorObject $_ -ChangedPaths $changedPathsForBundle -ValidatorMode $(if ($Config.ValidateRagAfterRefresh) { 'validate' } else { 'skip' }) -BuildMode 'incremental' -Metadata @{
                generate_user_documentation = [bool]$Config.GenerateUserDocumentation
                generate_wiki_export = [bool]$Config.GenerateWikiExport
                run_skill_preflight_gate = [bool]$Config.RunSkillPreflightGate
            } | Out-Null
        }

        throw
    }
}
