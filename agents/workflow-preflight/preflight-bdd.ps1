Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Add-BddChecks {
    param(
        [System.Collections.Generic.List[object]]$Checks,
        [string]$RepoRoot,
        [string]$FrontendRoot
    )

    $stepFiles = @()
    if (Test-Path -Path $FrontendRoot) {
        $stepFiles = Get-ChildItem -Path $FrontendRoot -Recurse -File -Filter '*.ts' |
            Where-Object { $_.FullName -like '*\tests\steps\*' }
    }

    $stepRegex = '^[ \t]*(Given|When|Then)\([ \t]*[''\"]([^''\"]+)[''\"]'
    $moduleWorldRegex = '^[ \t]*(const|let|var)[ \t]+world[ \t]*=[ \t]*\{'
    $definitions = @{}
    $moduleWorldMessages = New-Object System.Collections.Generic.List[string]
    $genericStepMessages = New-Object System.Collections.Generic.List[string]

    $genericStepExact = @(
        'i save the form',
        'i click the button',
        'i open the page',
        'i submit',
        'it should work',
        'it should pass',
        'it works',
        'it passes'
    )

    $genericStepRegexes = @(
        '^(i\s+(save|click|open|submit|run|load))$',
        '^(it\s+should\s+(work|pass|succeed))$'
    )

    foreach ($file in $stepFiles) {
        $lines = @(Get-Content -Path $file.FullName)
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $line = $lines[$i]
            $match = [regex]::Match($line, $stepRegex)
            if (-not $match.Success) { continue }

            $key = $match.Groups[2].Value.Trim()
            if (-not $definitions.ContainsKey($key)) {
                $definitions[$key] = New-Object System.Collections.Generic.List[string]
            }

            $relative = $file.FullName.Replace($RepoRoot + '\\', '')
            $definitions[$key].Add("${relative}:$($i + 1)")

            $normalizedKey = $key.Trim().ToLowerInvariant()
            $isGenericExact = $genericStepExact -contains $normalizedKey
            $isGenericRegex = $false
            foreach ($pattern in $genericStepRegexes) {
                if ([regex]::IsMatch($normalizedKey, $pattern)) {
                    $isGenericRegex = $true
                    break
                }
            }

            if ($isGenericExact -or $isGenericRegex) {
                $genericStepMessages.Add("generic step phrase usage: ${relative}:$($i + 1) -> '$key'")
            }
        }

        for ($i = 0; $i -lt $lines.Count; $i++) {
            if (-not [regex]::IsMatch($lines[$i], $moduleWorldRegex)) { continue }
            $relative = $file.FullName.Replace($RepoRoot + '\\', '')
            $moduleWorldMessages.Add("module world state usage: ${relative}:$($i + 1)")
        }
    }

    $duplicateMessages = New-Object System.Collections.Generic.List[string]
    foreach ($entry in $definitions.GetEnumerator()) {
        if ($entry.Value.Count -gt 1) {
            $locations = [string]::Join(', ', $entry.Value)
            $duplicateMessages.Add("Duplicate step: '$($entry.Key)' -> $locations")
        }
    }

    $Checks.Add((New-CheckResult -Name 'bdd-duplicate-step-definitions' -Passed ($duplicateMessages.Count -eq 0) -Messages $duplicateMessages))
    $Checks.Add((New-CheckResult -Name 'bdd-world-state-in-context-only' -Passed ($moduleWorldMessages.Count -eq 0) -Messages $moduleWorldMessages))
    $Checks.Add((New-CheckResult -Name 'bdd-no-generic-step-phrases' -Passed ($genericStepMessages.Count -eq 0) -Messages $genericStepMessages))
}
