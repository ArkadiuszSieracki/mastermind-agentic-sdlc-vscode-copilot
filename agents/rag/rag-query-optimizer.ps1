Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-ApproxTokenCount {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return 0 }
    return [int][Math]::Ceiling($Text.Length / 4.0)
}

function Get-LineCount {
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) { return 0 }
    return @([regex]::Split($Text, "`r?`n")).Count
}

function Get-GraphVersionStamp {
    param([string]$NodesPath, [string]$EdgesPath)
    $nodesInfo = Get-Item -Path $NodesPath
    $edgesTicks = 0; $edgesLength = 0
    if (Test-Path $EdgesPath) {
        $edgesInfo = Get-Item -Path $EdgesPath
        $edgesTicks = $edgesInfo.LastWriteTimeUtc.Ticks
        $edgesLength = $edgesInfo.Length
    }
    return "$($nodesInfo.LastWriteTimeUtc.Ticks)|$($nodesInfo.Length)|$edgesTicks|$edgesLength"
}

function Get-Sha256Hex {
    param([string]$Text)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash($bytes)
        return [System.BitConverter]::ToString($hash).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }
}

function Get-CachedQueryOutput {
    param([string]$CachePath, [string]$Signature, [int]$TtlMinutes)
    if (-not (Test-Path $CachePath)) { return $null }

    try {
        $raw = Get-Content -Path $CachePath -Raw
        if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
        $entries = @($raw | ConvertFrom-Json)
    }
    catch { return $null }

    $threshold = (Get-Date).ToUniversalTime().AddMinutes(-1 * $TtlMinutes)
    $signatureExpected = $Signature.Trim()
    $allowFallback = ($entries.Count -eq 1)
    $fallback = $null
    foreach ($entry in $entries) {
        $entrySignature = ''
        if ($null -ne $entry -and $null -ne $entry.PSObject.Properties['signature']) {
            $entrySignature = ([string]$entry.signature).Trim()
        }

        $created = [datetime]::MinValue
        $createdRaw = ''
        if ($null -ne $entry -and $null -ne $entry.PSObject.Properties['created_at']) {
            $createdRaw = [string]$entry.created_at
        }
        if (-not [datetime]::TryParse($createdRaw, [ref]$created)) { continue }

        if ($created -lt $threshold) { continue }
        if ($entrySignature -eq $signatureExpected) { return $entry.output }
        if ($allowFallback -and $null -eq $fallback) { $fallback = $entry.output }
    }
    return $fallback
}

function Save-QueryOutputToCache {
    param([string]$CachePath, [string]$Signature, [object]$Output, [int]$MaxEntries)
    $entries = New-Object System.Collections.Generic.List[object]
    if (Test-Path $CachePath) {
        try {
            $raw = Get-Content -Path $CachePath -Raw
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                foreach ($entry in @($raw | ConvertFrom-Json)) {
                    $entrySignature = ''
                    if ($null -ne $entry -and $null -ne $entry.PSObject.Properties['signature']) {
                        $entrySignature = [string]$entry.signature
                    }
                    if ($entrySignature -ne $Signature) { $entries.Add($entry) }
                }
            }
        }
        catch { $entries = New-Object System.Collections.Generic.List[object] }
    }

    $entries.Add([PSCustomObject]@{ signature = $Signature; created_at = (Get-Date).ToUniversalTime().ToString('o'); output = $Output })
    $trimmed = @($entries.ToArray() | Sort-Object {
            $parsed = [datetime]::MinValue
            $rawDate = ''
            if ($null -ne $_ -and $null -ne $_.PSObject.Properties['created_at']) {
                $rawDate = [string]$_.created_at
            }
            if (-not [string]::IsNullOrWhiteSpace($rawDate)) {
                [void][datetime]::TryParse($rawDate, [ref]$parsed)
            }
            $parsed
        } -Descending | Select-Object -First $MaxEntries)
    $dir = Split-Path -Path $CachePath -Parent
    if (-not [string]::IsNullOrWhiteSpace($dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $trimmed | ConvertTo-Json -Depth 10 | Set-Content -Path $CachePath -Encoding UTF8
}

function New-ContextWindow {
    param([object[]]$Results, [int]$MaxNodes, [int]$MaxNodeTextChars, [int]$CharBudget)
    $windowNodes = New-Object System.Collections.Generic.List[object]
    $usedChars = 0
    foreach ($result in $Results) {
        if ($windowNodes.Count -ge $MaxNodes) { break }
        $node = $result.node
        $text = if ($node.text) { [string]$node.text } else { '' }
        if ($text.Length -gt $MaxNodeTextChars) { $text = $text.Substring(0, $MaxNodeTextChars) }
        $draftChars = ([string]$node.title).Length + ([string]$node.id).Length + $text.Length
        if (($usedChars + $draftChars) -gt $CharBudget) { break }

        $windowNodes.Add([PSCustomObject]@{
                id = [string]$node.id; type = [string]$node.type; domain = [string]$node.domain
                title = [string]$node.title; text = $text; score = [int]$result.score; freshness = [string]$result.freshness
            })
        $usedChars += $draftChars
    }

    $capsules = @($windowNodes.ToArray() | Group-Object domain | ForEach-Object {
            $domainName = if ([string]::IsNullOrWhiteSpace([string]$_.Name)) { 'general' } else { [string]$_.Name }
            $topType = ($_.Group | Group-Object type | Sort-Object Count -Descending | Select-Object -First 1).Name
            "${domainName}: nodes=$($_.Count), top_type=$topType"
        })

    return [PSCustomObject]@{ node_count = $windowNodes.Count; total_chars = $usedChars; nodes = @($windowNodes.ToArray()); capsules = $capsules }
}

function Get-DeterministicAnswer {
    param([string]$Query, [object[]]$Nodes, [string]$Domain)
    $queryLower = $Query.ToLowerInvariant()
    if ($queryLower -notmatch 'status|metryk|metrics|wfi|vpr|pfr|srr|trend|incydent|incident|change set|test signal|workflow') { return $null }

    $scopeNodes = if ([string]::IsNullOrWhiteSpace($Domain)) { $Nodes } else { @($Nodes | Where-Object { $_.domain -eq $Domain }) }
    $trend = $scopeNodes | Where-Object { $_.type -eq 'trend_snapshot' } | Select-Object -First 1
    $incidentCount = @($scopeNodes | Where-Object { $_.type -eq 'incident' }).Count
    $testSignalCount = @($scopeNodes | Where-Object { $_.type -eq 'test_signal' }).Count
    $changeSetCount = @($scopeNodes | Where-Object { $_.type -eq 'change_set' }).Count
    if ($null -eq $trend -and $incidentCount -eq 0 -and $testSignalCount -eq 0 -and $changeSetCount -eq 0) { return $null }

    $trendText = if ($null -ne $trend -and $trend.text) { [string]$trend.text } else { 'trend=NA' }
    $domainText = if ([string]::IsNullOrWhiteSpace($Domain)) { 'all' } else { $Domain }
    $answer = "status[$domainText]: incidents=$incidentCount | test_signals=$testSignalCount | change_sets=$changeSetCount | $trendText"
    return [PSCustomObject]@{ mode = 'deterministic'; text = $answer }
}

function Get-DeterministicSeedResults {
    param([object[]]$Nodes, [string]$Domain, [int]$Limit)
    $types = @('workflow_stats', 'trend_snapshot', 'ownership_profile', 'decision', 'test_signal', 'incident', 'change_set')
    $filtered = $Nodes | Where-Object {
        $types -contains [string]$_.type -and ([string]::IsNullOrWhiteSpace($Domain) -or [string]$_.domain -eq $Domain)
    } | Select-Object -First $Limit

    return @($filtered | ForEach-Object {
            [PSCustomObject]@{ score = 0; freshness = 'unknown'; token_hits = 0; degree = 0; node = $_ }
        })
}

function Write-QueryTelemetry {
    param([string]$Path, [hashtable]$Data)
    $dir = Split-Path -Path $Path -Parent
    if (-not [string]::IsNullOrWhiteSpace($dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

    $columns = @(
        'date', 'query_hash', 'answer_mode', 'workflow_phase', 'query_type', 'cache_hit', 'result_count', 'actionable_hit',
        'freshness_hit_rate', 'decision_grounding_rate', 'context_chars', 'context_lines', 'output_chars_generated',
        'output_lines_generated', 'context_waste_ratio', 'input_tokens_est', 'output_tokens_est', 'latency_ms',
        'usefulness_score', 'top_node_ids', 'transparency_verdict', 'transparency_rejected'
    )
    $header = ($columns -join ',')

    if (Test-Path $Path) {
        $existingHeader = Get-Content -Path $Path -TotalCount 1
        if ([string]$existingHeader -ne $header) {
            $stamp = (Get-Date).ToString('yyyyMMddHHmmss')
            $archivePath = "$Path.legacy-$stamp"
            Move-Item -Path $Path -Destination $archivePath -Force
            Set-Content -Path $Path -Value $header -Encoding UTF8
        }
    }
    else {
        Set-Content -Path $Path -Value $header -Encoding UTF8
    }

    $invariant = [System.Globalization.CultureInfo]::InvariantCulture
    $numericKeys = @(
        'cache_hit', 'result_count', 'actionable_hit', 'freshness_hit_rate', 'decision_grounding_rate', 'context_chars',
        'context_lines', 'output_chars_generated', 'output_lines_generated', 'context_waste_ratio', 'input_tokens_est',
        'output_tokens_est', 'latency_ms', 'usefulness_score', 'transparency_rejected'
    )

    $formatted = @{}
    foreach ($key in $columns) {
        $raw = if ($Data.ContainsKey($key)) { $Data[$key] } else { $null }
        if ($null -eq $raw) { $formatted[$key] = '' ; continue }
        if ($numericKeys -contains $key) {
            $num = 0.0
            if ([double]::TryParse([string]$raw, [System.Globalization.NumberStyles]::Float, $invariant, [ref]$num)) {
                $formatted[$key] = $num.ToString($invariant)
            }
            else {
                $formatted[$key] = '0'
            }
        }
        else {
            $formatted[$key] = [string]$raw
        }
    }

    $line = ($columns | ForEach-Object {
            '"' + $formatted[$_].Replace('"', '""') + '"'
        }) -join ','

    Add-Content -Path $Path -Value $line -Encoding UTF8
}

function Get-RagUsefulnessScore {
    param(
        [object[]]$Results,
        [int]$Limit,
        [int]$ContextChars,
        [int]$ContextCharBudget,
        [bool]$CacheHit,
        [string]$AnswerMode
    )

    $resultCount = @($Results).Count
    $coverage = if ($Limit -gt 0) { [Math]::Min(($resultCount / [double]$Limit), 1.0) } else { 0.0 }

    $actionableTypes = @('decision', 'business_capability', 'workflow_update', 'workflow_stats', 'trend_snapshot', 'incident', 'change_set', 'feature_summary', 'file_summary')
    $actionableCount = @($Results | Where-Object { $actionableTypes -contains [string]$_.node.type }).Count
    $actionability = if ($resultCount -gt 0) { $actionableCount / [double]$resultCount } else { 0.0 }

    $compactness = if ($ContextCharBudget -gt 0) { 1.0 - [Math]::Min(($ContextChars / [double]$ContextCharBudget), 1.0) } else { 0.0 }
    $cacheScore = if ($CacheHit) { 1.0 } else { 0.0 }
    $modeScore = if ($AnswerMode -eq 'deterministic') { 1.0 } else { 0.0 }

    $score = ($coverage * 0.35) + ($actionability * 0.35) + ($compactness * 0.20) + ($cacheScore * 0.05) + ($modeScore * 0.05)
    return [Math]::Round(($score * 100.0), 2)
}
