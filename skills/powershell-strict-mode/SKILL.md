---
name: powershell-strict-mode
description: "Rules for writing reliable PowerShell with Set-StrictMode -Version Latest: mandatory @(), avoiding .Count on unknown type, safe null comparisons, variable interpolation, type conversion. Generate scripts adapted to current machine - detect Pester version, PSVersion, and available modules instead of hardcoding. Use for: PropertyNotFound, NullReference, UnexpectedToken errors in PS1 scripts, RAG agents, CI pipelines, Invoke-Pester on Pester 3.x."
argument-hint: "Paste PS1 code fragment or error description (for example: 'The property Count cannot be found', 'ambiguous parameter'); the skill will return root-cause lines, corrected snippet, and verification checklist."
---

# powershell-strict-mode

Goal: eliminate classes of errors caused by `Set-StrictMode -Version Latest` and PowerShell typing nuances.

## Mandatory rules

### 1. Always wrap filters with `@()`

`Where-Object`, `Select-Object`, `Group-Object` can return:

- `$null` - when 0 matches
- single object - when 1 match
- array - when 2+ matches

In StrictMode, calling `.Count` or `.Length` on `$null` or PSCustomObject throws `PropertyNotFoundStrict`.

```powershell
# WRONG - error if 0 or 1 result
$items = $nodes | Where-Object { $_.type -eq 'feature' }
$items.Count   # <- PropertyNotFoundStrict in strict mode

# CORRECT - always array
$items = @($nodes | Where-Object { $_.type -eq 'feature' })
$items.Count   # safe
```

### 2. Do not execute pipeline twice for Count + data

```powershell
# WRONG - two passes, second can be PSObject without Count
$extAll = ($nodes | Where-Object { $_.type -eq 'external_dependency' }).Count
$extNoDomain = ($nodes | Where-Object { $_.type -eq 'external_dependency' -and ... }).Count

# CORRECT - one @() per required collection
$extAll      = @($nodes | Where-Object { $_.type -eq 'external_dependency' })
$extNoDomain = @($extAll | Where-Object { [string]::IsNullOrWhiteSpace($_.domain) })
$pct = if ($extAll.Count -gt 0) { $extNoDomain.Count / $extAll.Count * 100 } else { 0 }
```

### 3. Regex in single-quoted strings - special characters without escape hell

Use `'...'` (single-quoted) for regex instead of `"..."` (double-quoted).
In double-quoted strings, `['\"]` is interpreted incorrectly by PS parser as a char array.

```powershell
# WRONG - Unexpected token ']' (double-quoted + bracket)
if ($line -match "import\s+.*from\s+['\"]([^'\"]+)['\"]") { ... }

# CORRECT - single-quoted, '' is escaped apostrophe
if ($line -match 'import\s+.*from\s+[''"]([^''"]+)[''"]') { ... }
```

### 4. Null checks before property access

```powershell
# WRONG - error if $node is null
if ($node.metadata.PSObject.Properties['hash']) { ... }

# CORRECT
if ($null -ne $node -and $null -ne $node.metadata -and $node.metadata.PSObject.Properties['hash']) { ... }
```

### 5. Type conversion with Measure-Object

`Measure-Object -Average` returns an object, not a number:

```powershell
# WRONG
$avg = ($lengths | Measure-Object -Average).Average   # can be double
[int]$avg  # OK only if not $null

# CORRECT - guard for empty collection
$avg = if ($lengths.Count -gt 0) { [int](($lengths | Measure-Object -Average).Average) } else { 0 }
```

### 6. Collection interpolation in strings

```powershell
# WRONG - prints "System.Object[]" or nothing
"deps=$namespaces"

# CORRECT
"deps=$($namespaces -join ',')"
```

### 7. Safe access to PSObject.Properties in strict mode

```powershell
# Always verify Properties exists before indexing
if ($obj.PSObject.Properties['myProp']) {
    $val = $obj.myProp
}
```

### 8. Value-returning functions - avoid mixing Write-Host with return

```powershell
# WRONG - Write-Host can leak into output stream in some contexts
function Get-Count { Write-Host "debug"; return 5 }

# CORRECT - debug to stream 2 (stderr)
function Get-Count { Write-Verbose "debug"; return 5 }
```

## Generate scripts adapted to machine

When generating or editing any PS1 script, **do not hardcode**:

- module versions (Pester, PSReadLine, Az, ...)
- machine-specific absolute paths
- CLI flags that exist only in specific module version
- noisy success stdout when script supports `quiet|normal|diagnostic` or `EmitJson`

If script returns parseable JSON, keep success output in `quiet` by default, and print diagnostics only in `diagnostic` or save into bundle after failure.

### Rule: detect first, then use

Instead:

```powershell
# WRONG - assumes specific version
Invoke-Pester -Output Detailed
$pesterVer = '3.4.0'
```

Always:

```powershell
# CORRECT - detect what is installed
$pesterMod = Get-Module -ListAvailable Pester |
    Sort-Object Version -Descending | Select-Object -First 1
if ($null -eq $pesterMod) { throw 'Pester not installed' }
# ... then branch by $pesterMod.Version.Major
```

### What to detect before script generation

| What you need         | How to detect                                                                                             |
| --------------------- | --------------------------------------------------------------------------------------------------------- |
| Pester version        | `(Get-Module -ListAvailable Pester \| Sort-Object Version -Descending \| Select-Object -First 1).Version` |
| PS version            | `$PSVersionTable.PSVersion.Major`                                                                         |
| Module availability   | `Get-Module -ListAvailable <name>` - verify if `$null`                                                   |
| Tool path             | `Get-Command dotnet -ErrorAction SilentlyContinue`                                                        |
| node_modules exists   | `Test-Path 'frontend-app/node_modules'`                                                                   |

### Example: test-running script with auto-detection

```powershell
$pesterMod = Get-Module -ListAvailable Pester |
    Sort-Object Version -Descending | Select-Object -First 1
if ($null -eq $pesterMod) { throw 'Pester not installed' }
Import-Module $pesterMod.ModuleBase -Force

if ($pesterMod.Version.Major -ge 5) {
    $cfg = [PesterConfiguration]::Default
    $cfg.Run.Path = @('.github/agents/tests')
    $cfg.Output.Verbosity = 'Detailed'
    Invoke-Pester -Configuration $cfg
} elseif ($pesterMod.Version.Major -eq 4) {
    Invoke-Pester -Path '.github/agents/tests' -Show All
} else {
    # Pester 3.x: plain call - -Output and -Show do not exist
    Invoke-Pester '.github/agents/tests'
}
```

### Script generation checklist

- [ ] No hardcoded module version - use `Get-Module -ListAvailable`
- [ ] No CLI flag without checking whether version supports it
- [ ] No developer-specific absolute paths
- [ ] `Test-Path` before each operation on external file
- [ ] Pester flags adjusted to `$pesterMod.Version.Major`

---

## Running Pester tests - dynamic version detection

Do not hardcode Pester version or CLI flags. Call the proper branch based on what is installed.

```powershell
function Invoke-PesterCompat {
    param([string[]]$Path)

    # Detect highest available version - do not assume a specific one
    $pesterMod = Get-Module -ListAvailable Pester |
        Sort-Object Version -Descending |
        Select-Object -First 1

    if ($null -eq $pesterMod) {
        throw 'Pester is not installed. Run: Install-Module Pester -Force'
    }

    Import-Module $pesterMod.ModuleBase -Force

    if ($pesterMod.Version.Major -ge 5) {
        # Pester 5+: new API with -Output and PesterConfiguration
        $cfg = [PesterConfiguration]::Default
        $cfg.Run.Path      = $Path
        $cfg.Output.Verbosity = 'Detailed'
        Invoke-Pester -Configuration $cfg
    }
    elseif ($pesterMod.Version.Major -eq 4) {
        # Pester 4: -Show instead of -Output
        Invoke-Pester -Path $Path -Show All
    }
    else {
        # Pester 3.x (for example 3.4.0): plain call - no -Output, no -Show
        # -Output Detailed and -OutputFormat Detailed cause ambiguous parameter error
        Invoke-Pester $Path
    }
}
```

    ### Usage example in agent / CI script

```powershell
# All RAG tests
Invoke-PesterCompat -Path @('.github/agents/tests')

# One file
Invoke-PesterCompat -Path @('.github/agents/tests/rag-workflow.Tests.ps1')

# Or inline - version detection without helper
$pesterVer = (Get-Module -ListAvailable Pester | Sort-Object Version -Descending | Select-Object -First 1).Version
if ($pesterVer.Major -ge 5) {
    Invoke-Pester -Path '.github/agents/tests' -Output Detailed
} elseif ($pesterVer.Major -eq 4) {
    Invoke-Pester -Path '.github/agents/tests' -Show All
} else {
    Invoke-Pester '.github/agents/tests'
}
```

### What NOT to do (Pester 3.x)

```powershell
Invoke-Pester -Output Detailed          # error: ambiguous parameter
Invoke-Pester -OutputFormat Detailed    # error: unsupported flag
Invoke-Pester -Output NUnitXml          # error: ambiguous parameter
```

## Checklist before saving PS1 script

- [ ] Each `Where-Object` / `Select-Object` / `Group-Object` whose output uses `.Count` is wrapped in `@()`
- [ ] Regex with `[` `]` `'` `"` uses single-quoted string
- [ ] `Measure-Object` has guard `if ($coll.Count -gt 0)`
- [ ] No double pipeline for the same collection - use one `@()` instead
- [ ] `$null` check before PSObject.Properties access
- [ ] Array interpolation via `-join`, not directly in `"..."`
- [ ] Script has `Set-StrictMode -Version Latest` and `$ErrorActionPreference = 'Stop'` at the top

## Example safe script pattern

```powershell
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$nodes = @(Get-Content 'nodes.jsonl' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
    ForEach-Object { $_ | ConvertFrom-Json })

$features  = @($nodes | Where-Object { $_.type -in @('feature', 'feature_summary') })
$extAll    = @($nodes | Where-Object { $_.type -eq 'external_dependency' })
$extBad    = @($extAll | Where-Object { [string]::IsNullOrWhiteSpace($_.domain) })
$pctBad    = if ($extAll.Count -gt 0) { [Math]::Round($extBad.Count / $extAll.Count * 100, 1) } else { 0 }

$lengths   = @($nodes | Where-Object { -not [string]::IsNullOrWhiteSpace($_.text) } |
    ForEach-Object { [int]$_.text.Length })
$avgChars  = if ($lengths.Count -gt 0) { [int](($lengths | Measure-Object -Average).Average) } else { 0 }

Write-Output "features=$($features.Count) | avg_chars=$avgChars | ext_no_domain=$pctBad%"
```
