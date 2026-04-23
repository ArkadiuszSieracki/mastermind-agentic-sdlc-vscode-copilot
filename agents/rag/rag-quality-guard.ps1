Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

<#
.SYNOPSIS
RAG Quality Guard — fail-fast valve to prevent quality spiral

.DESCRIPTION
Monitors rag-trend-history.csv and detects quality degradation.
- If 2 consecutive entries have quality_status=BLOCK → fail immediately
- If quality_status=WARN and blockers contain BLOCK-level issues → warn + recommend refresh
- Designed to be called in workflow-metrics-finalize.ps1 before any other finalize step

.PARAMETER TrendHistoryPath
Path to rag-trend-history.csv

.PARAMETER FailOnConsecutiveBlock
If true, fail if 2+ consecutive entries show BLOCK status (default: $true)

.PARAMETER OutputMode
Output format: 'text', 'json', 'silent' (default: 'text')

.RETURNS
Object with properties:
- passed: $true/$false
- status: 'PASS'|'WARN'|'BLOCK'
- consecutive_block_count: int
- last_status: string
- blocker_reasons: string[]
- recommendation: string
#>

function Test-RagQualityGuard {
    param(
        [string]$TrendHistoryPath = '.mastermind/rag-trend-history.csv',
        [bool]$FailOnConsecutiveBlock = $true,
        [string]$OutputMode = 'text'
    )

    $result = [PSCustomObject]@{
        passed = $true
        status = 'PASS'
        consecutive_block_count = 0
        consecutive_warn_count = 0
        last_status = ''
        last_blockers = @()
        recommendation = ''
        message = ''
    }

    # Validate trend history exists
    if (-not (Test-Path $TrendHistoryPath)) {
        $result.message = "RAG trend history not found at $TrendHistoryPath"
        if ($OutputMode -eq 'text') {
            Write-Warning $result.message
        }
        return $result
    }

    # Read trend history
    try {
        $rows = @(Import-Csv -Path $TrendHistoryPath)

        if ($rows.Count -eq 0) {
            return $result
        }

        # Analyze last N rows for trend
        $lastN = @($rows | Select-Object -Last 5)
        $consecutiveBlocks = 0
        $consecutiveWarns = 0

        foreach ($row in @($lastN | Sort-Object timestamp)) {
            $status = [string]$row.quality_status
            if ($status -eq 'BLOCK') {
                $consecutiveBlocks++
                $consecutiveWarns = 0
            }
            elseif ($status -eq 'WARN') {
                $consecutiveWarns++
            }
            else {
                $consecutiveBlocks = 0
                $consecutiveWarns = 0
            }
        }

        $result.consecutive_block_count = $consecutiveBlocks
        $result.consecutive_warn_count = $consecutiveWarns
        $result.last_status = [string]$lastN[-1].quality_status
        $result.last_blockers = @(([string]$lastN[-1].quality_blockers) -split '\|' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

        # Determine verdict
        if ($consecutiveBlocks -ge 2) {
            $result.passed = $false
            $result.status = 'BLOCK'
            $result.message = "RAG QUALITY SPIRAL DETECTED: $consecutiveBlocks consecutive BLOCK entries. Immediate intervention required."
            $result.recommendation = "1. Run: .github/agents/rag-quality-recovery.ps1 -Mode full-rebuild`n2. Then: .github/agents/query-rag-graph.ps1 -Query 'status' -Test"
        }
        elseif ($consecutiveBlocks -eq 1 -and $consecutiveWarns -ge 1) {
            $result.passed = $true
            $result.status = 'WARN'
            $result.message = "RAG quality trend is downward. Blockers: $([string]::Join(', ', $result.last_blockers)). Monitor next iteration."
            $result.recommendation = "If next iteration also shows BLOCK, run full rebuild immediately."
        }
        elseif ($result.last_blockers -match 'feature_nodes:BLOCK|cap_count:BLOCK') {
            $result.passed = $true
            $result.status = 'WARN'
            $result.message = "RAG has known structural issues (feature nodes / capability granularity). Not blocking, but monitor."
            $result.recommendation = "When time allows: add more .feature files and refine capability rules granularity."
        }
        else {
            $result.passed = $true
            $result.status = 'PASS'
            $result.message = "RAG quality is healthy."
        }
    }
    catch {
        $result.message = "Error reading trend history: $_"
        $result.passed = $false
        $result.status = 'ERROR'
        if ($OutputMode -eq 'text') {
            Write-Error $result.message
        }
        return $result
    }

    # Output
    if ($OutputMode -eq 'text') {
        Write-Host ""
        Write-Host "=== RAG QUALITY GUARD ===" -ForegroundColor Cyan
        Write-Host ""
        
        $color = switch ($result.status) {
            'PASS' { 'Green' }
            'WARN' { 'Yellow' }
            'BLOCK' { 'Red' }
            default { 'White' }
        }
        
        Write-Host "Status: $($result.status)" -ForegroundColor $color
        Write-Host "Message: $($result.message)"
        Write-Host ""
        
        if ($result.recommendation) {
            Write-Host "Recommendation:" -ForegroundColor Yellow
            Write-Host $result.recommendation
            Write-Host ""
        }
        
        $verdict = if ($result.passed) { "✅ PASS" } else { "❌ FAIL" }
        Write-Host "Verdict: $verdict" -ForegroundColor $(if ($result.passed) { 'Green' } else { 'Red' })
    }
    elseif ($OutputMode -eq 'json') {
        $result | ConvertTo-Json
    }

    return $result
}

# Export

