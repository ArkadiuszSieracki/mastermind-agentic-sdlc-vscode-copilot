Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-SymbolPatterns {
    return @(
        @{ pattern = '^\s*class\s+([A-Za-z_][A-Za-z0-9_]*)'; group = 1 },
        @{ pattern = '^\s*def\s+([A-Za-z_][A-Za-z0-9_]*)\s*\('; group = 1 },
        @{ pattern = '^\s*function\s+([A-Za-z_][A-Za-z0-9_]*)\s*\('; group = 1 },
        @{ pattern = '^\s*(public|private|internal|protected)\s+.*\s+([A-Za-z_][A-Za-z0-9_]*)\s*\('; group = 2 },
        @{ pattern = '^\s*const\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*\('; group = 1 },
        @{ pattern = '^\s*export\s+function\s+([A-Za-z_][A-Za-z0-9_]*)\s*\('; group = 1 },
        @{ pattern = '^\s*(export\s+)?(interface|type|enum)\s+([A-Za-z_][A-Za-z0-9_]*)'; group = 3 }
    )
}

function Get-SymbolFromLine {
    param([string]$Line)

    foreach ($rule in (Get-SymbolPatterns)) {
        if ($Line -match $rule.pattern) { return [string]$Matches[$rule.group] }
    }
    return $null
}

function Get-DocLineFromLine {
    param([string]$Line)

    if ($Line -match '^\s*///\s*<summary>\s*(.+?)\s*(</summary>)?\s*$') { return $Matches[1].Trim() }
    if ($Line -match '^\s*\*\s+@(description|param)\s+(.+)') { return $Matches[2].Trim() }
    return $null
}

function Get-NamespaceLeafFromLine {
    param([string]$Line)

    if ($Line -match '^\s*using\s+([A-Za-z][A-Za-z0-9_.]+)\s*;') { return $Matches[1].Split('.')[-1] }
    if ($Line -match '^\s*import\s+.*from\s+[''"]([^''"]+)[''"]') {
        return (($Matches[1] -replace '^@/', '') -replace '.*/', '')
    }
    if ($Line -match '^\s*from\s+([A-Za-z][A-Za-z0-9_.]+)\s+import') { return $Matches[1].Split('.')[-1] }
    return $null
}

function Collect-FileSummaryData {
    param([string[]]$Lines)

    $symbols = New-Object System.Collections.Generic.List[string]
    $docLines = New-Object System.Collections.Generic.List[string]
    $namespaces = New-Object System.Collections.Generic.List[string]
    
    # Scan first 400 lines for symbols, docs, and namespaces
    foreach ($line in ($Lines | Select-Object -First 400)) {
        $symbol = Get-SymbolFromLine -Line $line
        if ($symbol) { $symbols.Add($symbol); continue }
        $docLine = Get-DocLineFromLine -Line $line
        if ($docLine) { $docLines.Add($docLine); continue }
        $leaf = Get-NamespaceLeafFromLine -Line $line
        if ($leaf -and $leaf.Length -gt 2) { $namespaces.Add($leaf) }
    }
    return [PSCustomObject]@{ symbols = $symbols; docLines = $docLines; namespaces = $namespaces }
}

function Get-FileType {
    param([string]$AbsolutePath)

    if ($AbsolutePath -match '\.feature$') { return 'bdd' }
    if ($AbsolutePath -match '\.(test|spec)\.(ts|tsx|js|jsx|cs)$') { return 'test' }
    if ($AbsolutePath -match 'Spec\.cs$') { return 'test' }
    if ($AbsolutePath -match 'Service\.cs|Service\.ts$|service\.ts$') { return 'service' }
    if ($AbsolutePath -match 'hook\.ts$|use[A-Z]') { return 'hook' }
    if ($AbsolutePath -match 'Component\.tsx$|component\.tsx$') { return 'component' }
    if ($AbsolutePath -match 'Model\.cs$|model\.ts$') { return 'model' }
    return 'unknown'
}

function Build-PreviewText {
    param([string]$Sample)

    $sampleClean = ($Sample -replace '\s+', ' ').Trim()
    if ($sampleClean.Length -gt 200) { return $sampleClean.Substring(0, 200) + '...' }
    return $sampleClean
}

function Build-FileSummaryText {
    param($Symbols, $Capabilities, $DocSummary, $Namespaces, [string]$FileType, [int]$LineCount, [string]$PreviewText)

    $safeNamespaces = @($Namespaces)
    $safeCapabilities = @($Capabilities)
    $safeSymbols = @($Symbols)

    $depsPart = if ($safeNamespaces.Count -gt 0) { '; deps=' + ($safeNamespaces -join ',') } else { '' }
    $docPart = if ($DocSummary) { '; doc=' + $DocSummary } else { '' }
    $typeTag = if ($FileType -ne 'unknown') { "; type=$FileType" } else { '' }
    $capPart = if ($safeCapabilities.Count -gt 0) { '; capabilities=' + ($safeCapabilities -join ',') } else { '' }
    return "symbols=$($safeSymbols -join ',')$capPart$docPart$depsPart$typeTag; lines=$LineCount; preview=$PreviewText"
}

function Get-FileSummaryData {
    param([string]$AbsolutePath)

    $lines = @(Get-Content -Path $AbsolutePath -ErrorAction SilentlyContinue)
    if ($lines.Count -eq 0) { return [PSCustomObject]@{ symbols = @(); summary = ''; capabilities = @() } }
    $collected = Collect-FileSummaryData -Lines $lines
    $symbols = @($collected.symbols | Select-Object -Unique | Select-Object -First 20)
    $namespaces = @($collected.namespaces | Select-Object -Unique | Select-Object -First 12)
    $sample = ($lines | Select-Object -First 250) -join ' '
    $capabilities = Get-CapabilitiesFromText -Text $sample
    $docSummary = ($collected.docLines | Select-Object -Unique | Select-Object -First 3) -join ' | '
    $summary = Build-FileSummaryText -Symbols $symbols -Capabilities $capabilities -DocSummary $docSummary -Namespaces $namespaces -FileType (Get-FileType -AbsolutePath $AbsolutePath) -LineCount $lines.Count -PreviewText (Build-PreviewText -Sample $sample)
    return [PSCustomObject]@{ symbols = @($symbols); summary = $summary; capabilities = @($capabilities) }
}