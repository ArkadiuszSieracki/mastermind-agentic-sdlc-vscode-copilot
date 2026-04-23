Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $scriptDir 'workflow-user-docs-template-pl.ps1')
. (Join-Path $scriptDir 'workflow-user-docs-template-en.ps1')

function Resolve-DocsPath {
    param([string]$Root, [string]$Path)

    if ([System.IO.Path]::IsPathRooted($Path)) { return $Path }
    return Join-Path $Root $Path
}

function Convert-ToRelativePath {
    param([string]$Root, [string]$AbsolutePath)

    return (Resolve-Path $AbsolutePath).Path.Replace($Root, '').TrimStart('\\').Replace('\\', '/')
}

function Get-SlugValue {
    param([string]$Value, [string]$Fallback)

    $slug = ($Value.ToLowerInvariant() -replace '[^a-z0-9\-_/]+', '-').Trim('-')
    if ([string]::IsNullOrWhiteSpace($slug)) { return $Fallback }
    return $slug
}

function Write-DocsTree {
    param(
        [string]$Root,
        [string]$Language,
        [string]$DomainSlug,
        [string]$IterationSlug,
        [hashtable]$Content
    )

    $languageDir = Join-Path $Root $Language
    $domainDir = Join-Path $languageDir $DomainSlug
    $iterationDir = Join-Path $domainDir $IterationSlug
    New-Item -ItemType Directory -Path $iterationDir -Force | Out-Null

    $paths = @{
        languageIndex = Join-Path $languageDir 'README.md'
        domainIndex = Join-Path $domainDir 'README.md'
        iterationIndex = Join-Path $iterationDir 'README.md'
        userGuide = Join-Path $iterationDir 'user-guide.md'
        useCases = Join-Path $iterationDir 'use-cases.md'
        operations = Join-Path $iterationDir 'operations.md'
        workflowPhases = Join-Path $iterationDir 'workflow-phases.md'
    }

    Set-Content -Path $paths.languageIndex -Value $Content.languageIndex -Encoding UTF8
    Set-Content -Path $paths.domainIndex -Value $Content.domainIndex -Encoding UTF8
    Set-Content -Path $paths.iterationIndex -Value $Content.iterationIndex -Encoding UTF8
    Set-Content -Path $paths.userGuide -Value $Content.userGuide -Encoding UTF8
    Set-Content -Path $paths.useCases -Value $Content.useCases -Encoding UTF8
    Set-Content -Path $paths.operations -Value $Content.operations -Encoding UTF8
    Set-Content -Path $paths.workflowPhases -Value $Content.workflowPhases -Encoding UTF8

    return $paths
}

function Invoke-WorkflowUserDocsGeneration {
    param(
        [string]$IterationId,
        [string]$Date,
        [string]$Domain,
        [string]$SummaryLogPath,
        [string]$MetricsLogPath,
        [string]$OutputDir
    )

    if ([string]::IsNullOrWhiteSpace($IterationId)) { throw 'IterationId is required.' }

    $resolvedRoot = (Resolve-Path '.').Path
    $resolvedSummary = Resolve-DocsPath -Root $resolvedRoot -Path $SummaryLogPath
    $resolvedMetrics = Resolve-DocsPath -Root $resolvedRoot -Path $MetricsLogPath
    $resolvedOutputDir = Resolve-DocsPath -Root $resolvedRoot -Path $OutputDir

    if (-not (Test-Path $resolvedSummary)) { throw "Summary log not found: $resolvedSummary" }
    if (-not (Test-Path $resolvedMetrics)) { throw "Metrics log not found: $resolvedMetrics" }

    $summary = @(Import-Csv -Path $resolvedSummary | Where-Object { [string]$_.iteration_id -eq $IterationId } | Select-Object -Last 1)[0]
    $metrics = @(Import-Csv -Path $resolvedMetrics | Where-Object { [string]$_.iteration_id -eq $IterationId } | Select-Object -Last 1)[0]

    if ($null -eq $summary) { throw "Summary row not found for iteration: $IterationId" }
    if ($null -eq $metrics) { throw "Metrics row not found for iteration: $IterationId" }

    New-Item -ItemType Directory -Path $resolvedOutputDir -Force | Out-Null

    Set-Content -Path (Join-Path $resolvedOutputDir 'README.md') -Value @(
        '# Workflow Documentation',
        '',
        "Updated: $Date",
        '',
        '- Polish docs: [pl](./pl/README.md)',
        '- English docs: [en](./en/README.md)'
    ) -Encoding UTF8

    $data = @{
        IterationId = $IterationId
        Date = $Date
        Domain = $Domain
        DomainSlug = Get-SlugValue -Value $Domain -Fallback 'general'
        IterationSlug = Get-SlugValue -Value $IterationId -Fallback 'iteration'
        ShortReport = [string]$summary.short_report
        Friction = [string]$summary.main_friction_driver
        NextImprovement = [string]$summary.next_improvement
        Metrics = $metrics
    }

    $plPaths = Write-DocsTree -Root $resolvedOutputDir -Language 'pl' -DomainSlug $data.DomainSlug -IterationSlug $data.IterationSlug -Content (New-PolishWorkflowDocs -Data $data)
    $enPaths = Write-DocsTree -Root $resolvedOutputDir -Language 'en' -DomainSlug $data.DomainSlug -IterationSlug $data.IterationSlug -Content (New-EnglishWorkflowDocs -Data $data)

    return [PSCustomObject]@{
        iteration_id = $IterationId
        domain = $Domain
        docs_root = $resolvedOutputDir.Replace('\\', '/')
        docs_root_pl = Convert-ToRelativePath -Root $resolvedRoot -AbsolutePath (Join-Path $resolvedOutputDir 'pl')
        docs_root_en = Convert-ToRelativePath -Root $resolvedRoot -AbsolutePath (Join-Path $resolvedOutputDir 'en')
        iteration_index = Convert-ToRelativePath -Root $resolvedRoot -AbsolutePath $plPaths.iterationIndex
        user_guide = Convert-ToRelativePath -Root $resolvedRoot -AbsolutePath $plPaths.userGuide
        use_cases = Convert-ToRelativePath -Root $resolvedRoot -AbsolutePath $plPaths.useCases
        operations = Convert-ToRelativePath -Root $resolvedRoot -AbsolutePath $plPaths.operations
        workflow_phases = Convert-ToRelativePath -Root $resolvedRoot -AbsolutePath $plPaths.workflowPhases
        iteration_index_pl = Convert-ToRelativePath -Root $resolvedRoot -AbsolutePath $plPaths.iterationIndex
        user_guide_pl = Convert-ToRelativePath -Root $resolvedRoot -AbsolutePath $plPaths.userGuide
        use_cases_pl = Convert-ToRelativePath -Root $resolvedRoot -AbsolutePath $plPaths.useCases
        operations_pl = Convert-ToRelativePath -Root $resolvedRoot -AbsolutePath $plPaths.operations
        workflow_phases_pl = Convert-ToRelativePath -Root $resolvedRoot -AbsolutePath $plPaths.workflowPhases
        iteration_index_en = Convert-ToRelativePath -Root $resolvedRoot -AbsolutePath $enPaths.iterationIndex
        user_guide_en = Convert-ToRelativePath -Root $resolvedRoot -AbsolutePath $enPaths.userGuide
        use_cases_en = Convert-ToRelativePath -Root $resolvedRoot -AbsolutePath $enPaths.useCases
        operations_en = Convert-ToRelativePath -Root $resolvedRoot -AbsolutePath $enPaths.operations
        workflow_phases_en = Convert-ToRelativePath -Root $resolvedRoot -AbsolutePath $enPaths.workflowPhases
    }
}
