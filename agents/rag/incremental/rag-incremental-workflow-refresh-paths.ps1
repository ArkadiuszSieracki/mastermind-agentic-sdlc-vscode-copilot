Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Normalize-RelativePathForComparison {
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return ''
    }

    $normalized = $Path.Trim().Replace('\', '/')
    if ($normalized.StartsWith('./')) {
        $normalized = $normalized.Substring(2)
    }

    return $normalized.ToLowerInvariant()
}

function Resolve-WorkflowRefreshChangedPaths {
    param([string]$ResolvedRoot)

    $fallbackByKey = [ordered]@{
        workflow_metrics_log = '.mastermind/workflow-metrics-log.csv'
        workflow_summary_log = '.mastermind/workflow-summary-log.csv'
        workflow_chat_log = '.mastermind/workflow-chat-log.jsonl'
        requirement_capture_log = '.mastermind/requirement-capture.jsonl'
        powershell_execution_history = '.mastermind/powershell-execution-history.jsonl'
    }

    $artifactPaths = $null
    try {
        $artifactPaths = Get-ArtifactPaths -ProjectRoot $ResolvedRoot
    }
    catch {
        $artifactPaths = $null
    }

    $resolved = New-Object System.Collections.Generic.List[string]
    $resolvedRootNorm = [System.IO.Path]::GetFullPath($ResolvedRoot)

    foreach ($kv in $fallbackByKey.GetEnumerator()) {
        $candidateRelative = [string]$kv.Value

        if ($null -ne $artifactPaths -and $artifactPaths.ContainsKey($kv.Key)) {
            $configuredPath = [string]$artifactPaths[$kv.Key]
            if (-not [string]::IsNullOrWhiteSpace($configuredPath)) {
                $absoluteConfiguredPath = if ([System.IO.Path]::IsPathRooted($configuredPath)) {
                    [System.IO.Path]::GetFullPath($configuredPath)
                }
                else {
                    [System.IO.Path]::GetFullPath((Join-Path $ResolvedRoot $configuredPath))
                }

                if ($absoluteConfiguredPath.StartsWith($resolvedRootNorm, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $relativeConfiguredPath = $absoluteConfiguredPath.Substring($resolvedRootNorm.Length).TrimStart('/', '\')
                    if (-not [string]::IsNullOrWhiteSpace($relativeConfiguredPath)) {
                        $candidateRelative = $relativeConfiguredPath
                    }
                }
            }
        }

        $normalizedCandidate = Normalize-RelativePathForComparison -Path $candidateRelative
        if (-not [string]::IsNullOrWhiteSpace($normalizedCandidate)) {
            $resolved.Add($normalizedCandidate)
        }
    }

    return @($resolved | Select-Object -Unique)
}
