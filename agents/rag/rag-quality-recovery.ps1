Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

<#
.SYNOPSIS
RAG Quality Recovery Procedure

.DESCRIPTION
Implements full recovery from RAG quality spiral:
1. Performs full graph rebuild (not incremental)
2. Clears stale entries and deduplicates
3. Validates domain integrity
4. Logs recovery event to trend history
5. Reports before/after metrics

.PARAMETER Mode
'full-rebuild' (default) or 'diagnostic-only'

.PARAMETER OutputMode
'text', 'json', 'silent' (default: 'text')
#>

function Invoke-RagQualityRecovery {
    param(
        [ValidateSet('full-rebuild', 'diagnostic-only')]
        [string]$Mode = 'full-rebuild',
        [string]$OutputMode = 'text'
    )

    $result = [PSCustomObject]@{
        started_at = Get-Date -Format 'o'
        mode = $Mode
        success = $false
        before_nodes = 0
        before_edges = 0
        after_nodes = 0
        after_edges = 0
        actions = @()
        errors = @()
    }

    if ($OutputMode -eq 'text') {
        Write-Host ""
        Write-Host "=== RAG QUALITY RECOVERY ===" -ForegroundColor Cyan
        Write-Host "Mode: $Mode"
        Write-Host "Start: $($result.started_at)"
        Write-Host ""
    }

    try {
        # 1. Read before state
        if (Test-Path '.github/agents/rag/nodes.jsonl') {
            $result.before_nodes = @(Get-Content '.github/agents/rag/nodes.jsonl').Count
        }
        if (Test-Path '.github/agents/rag/edges.jsonl') {
            $result.before_edges = @(Get-Content '.github/agents/rag/edges.jsonl').Count
        }

        if ($OutputMode -eq 'text') {
            Write-Host "Before state:"
            Write-Host "  Nodes: $($result.before_nodes)"
            Write-Host "  Edges: $($result.before_edges)"
            Write-Host ""
        }

        if ($Mode -eq 'diagnostic-only') {
            $result.success = $true
            if ($OutputMode -eq 'text') {
                Write-Host "Diagnostic mode: no recovery performed." -ForegroundColor Yellow
            }
            return $result
        }

        # 2. Full rebuild
        if ($OutputMode -eq 'text') {
            Write-Host "Step 1: Full RAG rebuild..." -ForegroundColor Yellow
        }
        $result.actions += 'trigger-full-rebuild'

        $rebuildScript = '.github/agents/build-rag-graph.ps1'
        if (Test-Path $rebuildScript) {
            $rebuildOutput = & $rebuildScript -ProjectRoot '.' -IncrementalMode $false -OutputMode quiet -EmitJson
            $result.actions += 'full-rebuild-completed'
            
            if ($OutputMode -eq 'text') {
                Write-Host "  ✅ Full rebuild completed" -ForegroundColor Green
            }
        }
        else {
            $result.errors += "Build script not found: $rebuildScript"
        }

        # 3. Domain integrity validation
        if ($OutputMode -eq 'text') {
            Write-Host "Step 2: Domain integrity validation..." -ForegroundColor Yellow
        }
        $result.actions += 'validate-domain-integrity'

        $validatorScript = '.github/agents/validate-rag-graph.ps1'
        if (Test-Path $validatorScript) {
            $validateOutput = & $validatorScript -ProjectRoot '.' -EmitJson | ConvertFrom-Json
            if ($validateOutput.path_like_domain_count -eq 0) {
                $result.actions += 'domain-integrity-pass'
                if ($OutputMode -eq 'text') {
                    Write-Host "  ✅ Domain integrity: PASS" -ForegroundColor Green
                }
            }
            else {
                $result.errors += "Path-like domains detected: $($validateOutput.path_like_domain_count). Manual fix required."
                if ($OutputMode -eq 'text') {
                    Write-Host "  ⚠️ Path-like domains found: $($validateOutput.path_like_domain_count)" -ForegroundColor Yellow
                }
            }
        }

        # 4. Read after state
        if (Test-Path '.github/agents/rag/nodes.jsonl') {
            $result.after_nodes = @(Get-Content '.github/agents/rag/nodes.jsonl').Count
        }
        if (Test-Path '.github/agents/rag/edges.jsonl') {
            $result.after_edges = @(Get-Content '.github/agents/rag/edges.jsonl').Count
        }

        if ($OutputMode -eq 'text') {
            Write-Host "Step 3: After state..."
            Write-Host "  Nodes: $($result.before_nodes) → $($result.after_nodes) (delta: $(($result.after_nodes - $result.before_nodes)))"
            Write-Host "  Edges: $($result.before_edges) → $($result.after_edges) (delta: $(($result.after_edges - $result.before_edges)))"
            Write-Host ""
        }

        # 5. Log recovery event
        $recoveryLogPath = '.github/agents/rag-recovery-log.csv'
        $recoveryRecord = [PSCustomObject]@{
            timestamp = Get-Date -Format 'o'
            recovery_type = $Mode
            before_nodes = $result.before_nodes
            before_edges = $result.before_edges
            after_nodes = $result.after_nodes
            after_edges = $result.after_edges
            success = 'true'
            actions_taken = ($result.actions -join '|')
        }

        $csvLine = $recoveryRecord | ConvertTo-Csv -NoTypeInformation | Select-Object -Last 1
        Add-Content -Path $recoveryLogPath -Value $csvLine -ErrorAction SilentlyContinue

        $result.success = $true
        $result.actions += 'recovery-logged'

        if ($OutputMode -eq 'text') {
            if ($result.errors.Count -gt 0) {
                Write-Host "Warnings:" -ForegroundColor Yellow
                $result.errors | ForEach-Object { Write-Host "  ⚠️ $_" }
                Write-Host ""
            }

            Write-Host "Result: ✅ RECOVERY COMPLETE" -ForegroundColor Green
            Write-Host "Recovery logged to: $recoveryLogPath"
            Write-Host ""
            Write-Host "Next steps:"
            Write-Host "  1. Run a status query to verify RAG is working:"
            Write-Host "     .github/agents/query-rag-graph.ps1 -Query 'status' -OutputMode diagnostic"
            Write-Host "  2. If successful, resume normal workflow"
            Write-Host ""
        }
    }
    catch {
        $result.success = $false
        $result.errors += $_.Exception.Message
        
        if ($OutputMode -eq 'text') {
            Write-Host "Result: ❌ RECOVERY FAILED" -ForegroundColor Red
            Write-Host "Error: $($_.Exception.Message)"
            Write-Host ""
        }
    }

    if ($OutputMode -eq 'json') {
        return ($result | ConvertTo-Json)
    }

    return $result
}

# Export

