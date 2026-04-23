param(
    [string]$DocsRoot = 'docs',
    [string]$OutputDir = 'docs/wiki-pack',
    [string]$Domain = '',
    [string]$IterationId = '',
    [switch]$EmitJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = (Resolve-Path (Join-Path $scriptDir '..\..')).Path

function Resolve-RepoPath {
    param([string]$PathValue)

    if ([System.IO.Path]::IsPathRooted($PathValue)) {
        return $PathValue
    }

    return [System.IO.Path]::GetFullPath((Join-Path $repoRoot $PathValue))
}

$resolvedDocsRoot = Resolve-RepoPath -PathValue $DocsRoot
$resolvedOutputDir = Resolve-RepoPath -PathValue $OutputDir

if (-not (Test-Path $resolvedDocsRoot)) {
    throw "Docs root not found: $resolvedDocsRoot"
}

$allCandidates = @(Get-ChildItem -Path $resolvedDocsRoot -Recurse -Directory | Where-Object {
        (Test-Path (Join-Path $_.FullName 'user-guide.md')) -and
        (Test-Path (Join-Path $_.FullName 'use-cases.md')) -and
        (Test-Path (Join-Path $_.FullName 'operations.md')) -and
        (Test-Path (Join-Path $_.FullName 'workflow-phases.md'))
    })

if ($allCandidates.Count -eq 0) {
    throw 'No iteration docs found (user-guide.md/use-cases.md/operations.md/workflow-phases.md).'
}

$candidates = $allCandidates
if (-not [string]::IsNullOrWhiteSpace($Domain)) {
    $domainNorm = $Domain.Trim().ToLowerInvariant()
    $domainPattern = "[\\/]" + [Regex]::Escape($domainNorm) + "[\\/]"
    $candidates = @($candidates | Where-Object { $_.FullName.ToLowerInvariant() -match $domainPattern })
}
if (-not [string]::IsNullOrWhiteSpace($IterationId)) {
    $iterNorm = ($IterationId.Trim().ToLowerInvariant() -replace '[^a-z0-9\-_]+', '-').Trim('-')
    $candidates = @($candidates | Where-Object { $_.Name.ToLowerInvariant() -eq $iterNorm })
}

if ($candidates.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace($Domain) -and -not [string]::IsNullOrWhiteSpace($IterationId)) {
    # Fallback: gdy filtr iteracji nie pasuje 1:1, bierzemy najnowsza iteracje z domeny.
    $domainNorm = $Domain.Trim().ToLowerInvariant()
    $domainPattern = "[\\/]" + [Regex]::Escape($domainNorm) + "[\\/]"
    $candidates = @($allCandidates | Where-Object { $_.FullName.ToLowerInvariant() -match $domainPattern })
}

if ($candidates.Count -eq 0) {
    throw 'No docs match requested Domain/IterationId filter.'
}

$selected = @($candidates | Sort-Object LastWriteTime -Descending)[0]
$selectedDir = $selected.FullName
$selectedIteration = $selected.Name
$selectedDomain = (Split-Path -Parent $selectedDir | Split-Path -Leaf)

New-Item -ItemType Directory -Path $resolvedOutputDir -Force | Out-Null

$homePath = Join-Path $resolvedOutputDir '01-home.md'
$userGuidePath = Join-Path $resolvedOutputDir '02-user-guide.md'
$useCasesPath = Join-Path $resolvedOutputDir '03-use-cases.md'
$operationsPath = Join-Path $resolvedOutputDir '04-operations.md'
$phasesPath = Join-Path $resolvedOutputDir '05-workflow-phases.md'
$confluencePath = Join-Path $resolvedOutputDir 'CONFLUENCE_IMPORT.md'
$readmePath = Join-Path $resolvedOutputDir 'README.md'

Copy-Item -Path (Join-Path $selectedDir 'user-guide.md') -Destination $userGuidePath -Force
Copy-Item -Path (Join-Path $selectedDir 'use-cases.md') -Destination $useCasesPath -Force
Copy-Item -Path (Join-Path $selectedDir 'operations.md') -Destination $operationsPath -Force
Copy-Item -Path (Join-Path $selectedDir 'workflow-phases.md') -Destination $phasesPath -Force

$homeLines = @(
    '# Workflow Documentation Pack',
    '',
    "Domain: $selectedDomain",
    "Iteration: $selectedIteration",
    '',
    '## Pages',
    '',
    '- [User Guide](./02-user-guide.md)',
    '- [Use Cases](./03-use-cases.md)',
    '- [Operations](./04-operations.md)',
    '- [Workflow Phases](./05-workflow-phases.md)',
    '',
    '## Import Targets',
    '',
    '- Confluence: use CONFLUENCE_IMPORT.md (single merged markdown).',
    '- Generic wiki: upload numbered markdown files as pages.',
    '- Static site: use README.md as entry + numbered pages as navigation.'
)
Set-Content -Path $homePath -Value $homeLines -Encoding UTF8

$mergedLines = New-Object System.Collections.Generic.List[string]
$mergedLines.Add('# Workflow Documentation (Confluence Import)') | Out-Null
$mergedLines.Add('') | Out-Null
$mergedLines.Add("Domain: $selectedDomain") | Out-Null
$mergedLines.Add("Iteration: $selectedIteration") | Out-Null
$mergedLines.Add('') | Out-Null

$sections = @(
    @{ title = 'User Guide'; path = $userGuidePath },
    @{ title = 'Use Cases'; path = $useCasesPath },
    @{ title = 'Operations'; path = $operationsPath },
    @{ title = 'Workflow Phases'; path = $phasesPath }
)

foreach ($section in $sections) {
    $mergedLines.Add("## $($section.title)") | Out-Null
    $mergedLines.Add('') | Out-Null
    foreach ($line in (Get-Content -Path $section.path)) {
        if ($line -match '^#') { continue }
        $mergedLines.Add($line) | Out-Null
    }
    $mergedLines.Add('') | Out-Null
}

Set-Content -Path $confluencePath -Value @($mergedLines.ToArray()) -Encoding UTF8

$readmeLines = @(
    '# Wiki Export',
    '',
    "Generated from: docs/$selectedDomain/$selectedIteration",
    '',
    '- [Home](./01-home.md)',
    '- [Confluence Import](./CONFLUENCE_IMPORT.md)',
    '- [User Guide](./02-user-guide.md)',
    '- [Use Cases](./03-use-cases.md)',
    '- [Operations](./04-operations.md)',
    '- [Workflow Phases](./05-workflow-phases.md)'
)
Set-Content -Path $readmePath -Value $readmeLines -Encoding UTF8

function To-RepoRelativePath {
    param([string]$AbsolutePath)

    $full = [System.IO.Path]::GetFullPath($AbsolutePath)
    if ($full.StartsWith($repoRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $full.Substring($repoRoot.Length).TrimStart('\\').Replace('\', '/')
    }

    return $full.Replace('\', '/')
}

$result = [PSCustomObject]@{
    domain = $selectedDomain
    iteration = $selectedIteration
    output_dir = To-RepoRelativePath -AbsolutePath $resolvedOutputDir
    home = To-RepoRelativePath -AbsolutePath (Resolve-Path $homePath).Path
    confluence_import = To-RepoRelativePath -AbsolutePath (Resolve-Path $confluencePath).Path
}

if ($EmitJson) {
    $result | ConvertTo-Json -Depth 4
}
else {
    Write-Output "Wiki export generated: $($result.output_dir)"
    Write-Output "Home: $($result.home)"
    Write-Output "Confluence import: $($result.confluence_import)"
}
