Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'get-artifact-paths.ps1')
. (Join-Path $PSScriptRoot 'workflow-metrics-finalize-helpers.ps1')

function ConvertFrom-WorkflowStrictJson {
    param(
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        [object]$RawOutput,
        [Parameter(Mandatory = $true)]
        [string]$SourceName
    )

    return (ConvertFrom-WorkflowStrictJsonCore -RawOutput $RawOutput -SourceName $SourceName)
}

function Invoke-WorkflowFinalize {
    param([hashtable]$Config)

    $resolvedOutputMode = Resolve-WorkflowOutputMode -OutputMode ([string]$Config.OutputMode)
    $resolvedRoot = (Resolve-Path '.').Path
    $transcriptHandle = $null
    if ([bool]$Config.EnableTranscript) {
        $resolvedTranscriptPath = if ([string]::IsNullOrWhiteSpace([string]$Config.TranscriptPath)) {
            '.mastermind/diagnostics/finalize-transcript.log'
        }
        else {
            [string]$Config.TranscriptPath
        }
        $transcriptHandle = New-WorkflowTranscriptWriter -ProjectRoot $resolvedRoot -Path $resolvedTranscriptPath
    }

    $invariantCulture = [System.Globalization.CultureInfo]::InvariantCulture
    $rows = New-WorkflowMetricRows -Data $Config.MetricData -Culture $invariantCulture
    $row = $rows.row
    $summaryRow = $rows.summaryRow

    $csvLines = $row | ConvertTo-Csv -NoTypeInformation
    $summaryCsvLines = $summaryRow | ConvertTo-Csv -NoTypeInformation

    if ($Config.DryRun) {
        Write-Output $csvLines[0]
        Write-Output $csvLines[1]
        Write-Output $summaryCsvLines[0]
        Write-Output $summaryCsvLines[1]
        Write-WorkflowTranscriptLine -Handle $transcriptHandle -Message ("START finalize iteration={0} domain={1} output_mode={2} (dry_run=true)" -f $Config.IterationId, $Config.Domain, $resolvedOutputMode)
        return
    }

    if (-not $Config.RefreshRag) {
        throw 'RefreshRag=false is not allowed for finalized iterations. RAG must be refreshed after each iteration.'
    }

    try {
        Invoke-WorkflowFinalizeCore -Config $Config -ResolvedRoot $resolvedRoot -ResolvedOutputMode $resolvedOutputMode -TranscriptHandle $transcriptHandle -CsvLines $csvLines -SummaryCsvLines $summaryCsvLines
    }
    finally {
        Close-WorkflowTranscriptWriter -Handle $transcriptHandle
    }
}
