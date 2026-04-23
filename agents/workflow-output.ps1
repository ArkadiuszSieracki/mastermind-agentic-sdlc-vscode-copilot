Set-StrictMode -Version Latest

function Get-WorkflowExceptionObject {
    param([object]$ErrorObject)

    if ($null -eq $ErrorObject) {
        return $null
    }

    if ($ErrorObject -is [System.Management.Automation.ErrorRecord]) {
        return $ErrorObject.Exception
    }

    if ($ErrorObject -is [System.Exception]) {
        return $ErrorObject
    }

    return $null
}

function Get-WorkflowExceptionMessage {
    param([object]$ErrorObject)

    if ($null -eq $ErrorObject) {
        return ''
    }

    if ($ErrorObject -is [System.Management.Automation.ErrorRecord]) {
        return [string]$ErrorObject.Exception.Message
    }

    if ($ErrorObject -is [System.Exception]) {
        return [string]$ErrorObject.Message
    }

    return [string]$ErrorObject
}

function Test-WorkflowDiagnosticBundleRecorded {
    param(
        [object]$ErrorObject,
        [string]$Operation = ''
    )

    $exception = Get-WorkflowExceptionObject -ErrorObject $ErrorObject
    if ($null -eq $exception -or $null -eq $exception.Data) {
        return $false
    }

    $keys = @($exception.Data.Keys | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'workflow.diagnostic.*' })
    if ([string]::IsNullOrWhiteSpace($Operation)) {
        return $keys.Count -gt 0
    }

    return $keys -contains ("workflow.diagnostic.{0}" -f $Operation)
}

function Save-WorkflowDiagnosticBundle {
    param(
        [string]$ProjectRoot = '.',
        [string]$Operation,
        [string]$IterationId = '',
        [ValidateSet('quiet', 'normal', 'diagnostic')]
        [string]$OutputMode = 'quiet',
        [object]$ErrorObject,
        [string[]]$ChangedPaths = @(),
        [string]$ValidatorMode = '',
        [string]$BuildMode = '',
        [hashtable]$Metadata = @{}
    )

    if ([string]::IsNullOrWhiteSpace($Operation)) {
        throw 'Operation is required for diagnostic bundle.'
    }

    $exception = Get-WorkflowExceptionObject -ErrorObject $ErrorObject
    $diagnosticKey = "workflow.diagnostic.{0}" -f $Operation
    if ($null -ne $exception -and $exception.Data.Contains($diagnosticKey)) {
        return [string]$exception.Data[$diagnosticKey]
    }

    $resolvedRoot = (Resolve-Path $ProjectRoot).Path
    $diagnosticsDir = Join-Path $resolvedRoot '.github/agents/diagnostics'
    New-Item -ItemType Directory -Path $diagnosticsDir -Force | Out-Null

    $previewChangedPaths = @(
        $ChangedPaths |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
            ForEach-Object { $_.Replace('\\', '/') } |
            Select-Object -First 5
    )

    $bundle = [ordered]@{
        timestamp = (Get-Date).ToString('o')
        operation = $Operation
        iteration_id = $IterationId
        output_mode = $OutputMode
        exception_message = (Get-WorkflowExceptionMessage -ErrorObject $ErrorObject)
        changed_paths_count = @($ChangedPaths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count
        changed_paths_preview = @($previewChangedPaths)
    }

    if (-not [string]::IsNullOrWhiteSpace($ValidatorMode)) {
        $bundle.validator_mode = $ValidatorMode
    }

    if (-not [string]::IsNullOrWhiteSpace($BuildMode)) {
        $bundle.build_mode = $BuildMode
    }

    foreach ($entry in $Metadata.GetEnumerator() | Sort-Object Name) {
        if ($null -eq $entry.Value -or [string]::IsNullOrWhiteSpace([string]$entry.Key)) {
            continue
        }

        $bundle[[string]$entry.Key] = $entry.Value
    }

    $safeOperation = ($Operation -replace '[^a-z0-9\-]+', '-').Trim('-').ToLowerInvariant()
    $safeIterationId = if ([string]::IsNullOrWhiteSpace($IterationId)) {
        ''
    }
    else {
        '-' + (($IterationId -replace '[^a-z0-9\-_]+', '-').Trim('-').ToLowerInvariant())
    }
    $bundlePath = Join-Path $diagnosticsDir ((Get-Date -Format 'yyyyMMdd-HHmmssfff') + "-$safeOperation$safeIterationId.json")
    $bundle | ConvertTo-Json -Depth 8 | Set-Content -Path $bundlePath -Encoding UTF8

    $normalizedBundlePath = $bundlePath.Replace('\\', '/')
    if ($null -ne $exception) {
        $exception.Data[$diagnosticKey] = $normalizedBundlePath
    }

    Write-WorkflowDiagnostic -Message "Diagnostic bundle saved: $normalizedBundlePath" -OutputMode $OutputMode
    return $normalizedBundlePath
}

function Resolve-WorkflowOutputMode {
    param(
        [ValidateSet('quiet', 'normal', 'diagnostic')]
        [string]$OutputMode = 'quiet',
        [switch]$Quiet,
        [switch]$Diagnostic
    )

    $resolvedOutputMode = $OutputMode

    if ($Diagnostic) {
        $resolvedOutputMode = 'diagnostic'
    }

    if ($Quiet) {
        $resolvedOutputMode = 'quiet'
    }

    return $resolvedOutputMode
}

function Enable-DiagnosticOutput {
    param(
        [ValidateSet('quiet', 'normal', 'diagnostic')]
        [string]$OutputMode,
        [switch]$Diagnostic
    )

    $resolvedOutputMode = if ($PSBoundParameters.ContainsKey('OutputMode')) {
        Resolve-WorkflowOutputMode -OutputMode $OutputMode
    }
    else {
        Resolve-WorkflowOutputMode -OutputMode 'normal' -Diagnostic:$Diagnostic
    }

    if ($resolvedOutputMode -eq 'diagnostic') {
        return 'Continue'
    }

    return 'SilentlyContinue'
}

function Write-WorkflowInfo {
    param(
        [string]$Message,
        [ValidateSet('quiet', 'normal', 'diagnostic')]
        [string]$OutputMode,
        [switch]$Quiet,
        [switch]$EmitJson
    )

    $resolvedOutputMode = if ($PSBoundParameters.ContainsKey('OutputMode')) {
        Resolve-WorkflowOutputMode -OutputMode $OutputMode -Quiet:$Quiet
    }
    else {
        Resolve-WorkflowOutputMode -OutputMode 'normal' -Quiet:$Quiet
    }

    if ($resolvedOutputMode -ne 'normal' -or $EmitJson) {
        return
    }

    Write-Output $Message
}

function Write-WorkflowDiagnostic {
    param(
        [string]$Message,
        [ValidateSet('quiet', 'normal', 'diagnostic')]
        [string]$OutputMode,
        [switch]$Diagnostic
    )

    $resolvedOutputMode = if ($PSBoundParameters.ContainsKey('OutputMode')) {
        Resolve-WorkflowOutputMode -OutputMode $OutputMode
    }
    else {
        Resolve-WorkflowOutputMode -OutputMode 'normal' -Diagnostic:$Diagnostic
    }

    if ($resolvedOutputMode -ne 'diagnostic') {
        return
    }

    Write-Verbose $Message
}

function New-WorkflowTranscriptWriter {
    param(
        [string]$ProjectRoot,
        [string]$Path
    )

    $resolvedRoot = (Resolve-Path $ProjectRoot).Path
    $targetPath = Join-Path $resolvedRoot $Path
    $parentDir = Split-Path -Parent $targetPath
    if (-not [string]::IsNullOrWhiteSpace($parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }

    $writer = New-Object System.IO.StreamWriter($targetPath, $true, [System.Text.Encoding]::UTF8)
    $writer.AutoFlush = $true

    return [pscustomobject]@{
        path = $targetPath.Replace('\\', '/')
        writer = $writer
    }
}

function Write-WorkflowTranscriptLine {
    param(
        [object]$Handle,
        [string]$Message
    )

    try {
        if ($null -eq $Handle -or $null -eq $Handle.writer) {
            return
        }

        $timestamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
        $line = "[{0}] {1}" -f $timestamp, $Message
        $Handle.writer.WriteLine($line)
        $Handle.writer.Flush()
    }
    catch {
    }
}

function Close-WorkflowTranscriptWriter {
    param([object]$Handle)

    try {
        if ($null -eq $Handle -or $null -eq $Handle.writer) {
            return
        }

        $Handle.writer.Flush()
        $Handle.writer.Dispose()
    }
    catch {
    }
}