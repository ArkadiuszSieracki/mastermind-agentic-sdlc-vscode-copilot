Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-RepoRelativePath {
    param(
        [string]$RepoRoot,
        [string]$Path
    )

    $repoRootNormalized = $RepoRoot.Replace('\', '/').TrimEnd('/')
    $pathNormalized = $Path.Replace('\', '/').TrimEnd('/')

    if ($pathNormalized.StartsWith($repoRootNormalized + '/')) {
        return $pathNormalized.Substring($repoRootNormalized.Length + 1)
    }

    return $pathNormalized
}

function Test-ToolAvailable {
    param([string]$CommandName)

    return $null -ne (Get-Command $CommandName -ErrorAction SilentlyContinue)
}

function Invoke-ProcessCheck {
    param(
        [string]$Command,
        [string[]]$Arguments,
        [string]$WorkingDirectory
    )

    Push-Location $WorkingDirectory
    try {
        $output = & $Command @Arguments 2>&1
        $exitCode = if ($null -ne $LASTEXITCODE) { $LASTEXITCODE } else { 0 }

        return [PSCustomObject]@{
            ExitCode = $exitCode
            Output = @($output | ForEach-Object { $_.ToString() })
        }
    }
    finally {
        Pop-Location
    }
}

function Add-PowerShellSyntaxChecks {
    param(
        [System.Collections.Generic.List[object]]$Checks,
        [string]$RepoRoot,
        [string[]]$ResolvedPaths
    )

    $safePaths = @($ResolvedPaths | Where-Object { $null -ne $_ -and $_ -is [string] -and -not [string]::IsNullOrWhiteSpace($_) })
    $psFiles = @($safePaths | Where-Object { $_.ToLowerInvariant().EndsWith('.ps1') })
    if ($psFiles.Count -eq 0) {
        return
    }

    $messages = New-Object System.Collections.Generic.List[string]
    foreach ($path in $psFiles) {
        $tokens = $null
        $parseErrors = $null
        [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$parseErrors) | Out-Null

        if ([int](($parseErrors | Measure-Object).Count) -gt 0) {
            $relative = Get-RepoRelativePath -RepoRoot $RepoRoot -Path $path
            foreach ($parseError in $parseErrors) {
                $messages.Add("${relative}:$($parseError.Extent.StartLineNumber) $($parseError.Message)")
            }
        }
    }

    $Checks.Add((New-CheckResult -Name 'powershell-syntax-parse' -Passed ($messages.Count -eq 0) -Messages $messages))
}

function Add-PythonSyntaxChecks {
    param(
        [System.Collections.Generic.List[object]]$Checks,
        [string]$RepoRoot,
        [string[]]$ResolvedPaths
    )

    $safePaths = @($ResolvedPaths | Where-Object { $null -ne $_ -and $_ -is [string] -and -not [string]::IsNullOrWhiteSpace($_) })
    $pythonFiles = @($safePaths | Where-Object { $_.ToLowerInvariant().EndsWith('.py') })
    if ($pythonFiles.Count -eq 0) {
        return
    }

    if (-not (Test-ToolAvailable -CommandName 'python')) {
        $Checks.Add((New-CheckResult -Name 'python-syntax-compile' -Passed $true -Messages @('Skipped: python command not available.')))
        return
    }

    $messages = New-Object System.Collections.Generic.List[string]
    foreach ($path in $pythonFiles) {
        $result = Invoke-ProcessCheck -Command 'python' -Arguments @('-m', 'py_compile', $path) -WorkingDirectory $RepoRoot
        if ($result.ExitCode -ne 0) {
            $relative = Get-RepoRelativePath -RepoRoot $RepoRoot -Path $path
            $details = if ($result.Output.Count -gt 0) { [string]::Join(' | ', $result.Output) } else { 'python syntax validation failed' }
            $messages.Add("${relative}: $details")
        }
    }

    $Checks.Add((New-CheckResult -Name 'python-syntax-compile' -Passed ($messages.Count -eq 0) -Messages $messages))
}

function Add-DotNetBuildChecks {
    param(
        [System.Collections.Generic.List[object]]$Checks,
        [string]$RepoRoot,
        [string[]]$ResolvedPaths
    )

    $relativePaths = @($ResolvedPaths | ForEach-Object { Get-RepoRelativePath -RepoRoot $RepoRoot -Path $_ })
    $projects = New-Object System.Collections.Generic.List[string]

    if (@($relativePaths | Where-Object { $_ -like 'Martous/*' -and $_.ToLowerInvariant().EndsWith('.cs') }).Count -gt 0) {
        $projects.Add('Martous/Martous.csproj')
    }

    if (@($relativePaths | Where-Object { $_ -like 'Martous.Specs/*' -and $_.ToLowerInvariant().EndsWith('.cs') }).Count -gt 0) {
        $projects.Add('Martous.Specs/Martous.Specs.csproj')
    }

    if ($projects.Count -eq 0) {
        return
    }

    if (-not (Test-ToolAvailable -CommandName 'dotnet')) {
        $Checks.Add((New-CheckResult -Name 'dotnet-build-targeted' -Passed $true -Messages @('Skipped: dotnet command not available.')))
        return
    }

    $messages = New-Object System.Collections.Generic.List[string]
    foreach ($project in @($projects | Select-Object -Unique)) {
        $result = Invoke-ProcessCheck -Command 'dotnet' -Arguments @('build', $project, '-c', 'Debug', '--nologo', '--no-restore') -WorkingDirectory $RepoRoot
        if ($result.ExitCode -ne 0) {
            $outputPreview = @($result.Output | Select-Object -First 5)
            $details = if ($outputPreview.Count -gt 0) { [string]::Join(' | ', $outputPreview) } else { 'dotnet build failed' }
            $messages.Add("${project}: $details")
        }
    }

    $Checks.Add((New-CheckResult -Name 'dotnet-build-targeted' -Passed ($messages.Count -eq 0) -Messages $messages))
}

function Add-FrontendLintChecks {
    param(
        [System.Collections.Generic.List[object]]$Checks,
        [string]$RepoRoot,
        [string[]]$ResolvedPaths
    )

    $frontendFiles = New-Object System.Collections.Generic.List[string]
    foreach ($path in $ResolvedPaths) {
        $relative = Get-RepoRelativePath -RepoRoot $RepoRoot -Path $path
        $extension = [System.IO.Path]::GetExtension($relative).ToLowerInvariant()
        if ($relative.StartsWith('martous-front/', [System.StringComparison]::OrdinalIgnoreCase) -and @('.ts', '.tsx', '.js', '.jsx') -contains $extension) {
            $frontendFiles.Add($relative)
        }
    }

    if ($frontendFiles.Count -eq 0) {
        return
    }

    if (-not (Test-ToolAvailable -CommandName 'npm')) {
        $Checks.Add((New-CheckResult -Name 'frontend-lint-targeted' -Passed $true -Messages @('Skipped: npm command not available.')))
        return
    }

    $frontendDir = Join-Path $RepoRoot 'martous-front'
    $nodeModulesDir = Join-Path $frontendDir 'node_modules'
    if (-not (Test-Path $nodeModulesDir)) {
        $Checks.Add((New-CheckResult -Name 'frontend-lint-targeted' -Passed $true -Messages @('Skipped: martous-front/node_modules not found.')))
        return
    }

    $relativeArgs = @($frontendFiles | ForEach-Object { $_.Substring('martous-front/'.Length) })
    $lintArguments = @('run', 'lint', '--') + $relativeArgs
    $result = Invoke-ProcessCheck -Command 'npm' -Arguments $lintArguments -WorkingDirectory $frontendDir

    $messages = New-Object System.Collections.Generic.List[string]
    if ($result.ExitCode -ne 0) {
        $outputPreview = @($result.Output | Select-Object -First 10)
        $details = if ($outputPreview.Count -gt 0) { [string]::Join(' | ', $outputPreview) } else { 'frontend lint failed' }
        $messages.Add($details)
    }

    $Checks.Add((New-CheckResult -Name 'frontend-lint-targeted' -Passed ($messages.Count -eq 0) -Messages $messages))
}

function Get-MarkdownPowerShellCodeBlocks {
    param(
        [string]$Content
    )

    if ([string]::IsNullOrWhiteSpace($Content)) {
        return @()
    }

    $pattern = '(?ms)```powershell\s*\r?\n(.*?)\r?\n```'
    $regexHits = [System.Text.RegularExpressions.Regex]::Matches($Content, $pattern)
    $snippets = New-Object System.Collections.Generic.List[string]

    foreach ($hit in @($regexHits)) {
        $snippet = [string]$hit.Groups[1].Value
        if (-not [string]::IsNullOrWhiteSpace($snippet)) {
            $snippets.Add($snippet) | Out-Null
        }
    }

    return @($snippets)
}

function Add-PowerShellInstructionContractChecks {
    param(
        [System.Collections.Generic.List[object]]$Checks,
        [string]$RepoRoot,
        [string[]]$ResolvedPaths
    )

    $markdownFiles = @($ResolvedPaths | Where-Object { $_ -ne $null -and $_.ToLowerInvariant().EndsWith('.md') })
    if ($markdownFiles.Count -eq 0) {
        return
    }

    $messages = New-Object System.Collections.Generic.List[string]
    $snippetsToValidate = New-Object System.Collections.Generic.List[object]

    foreach ($path in $markdownFiles) {
        if (-not (Test-Path -Path $path)) {
            continue
        }

        $content = Get-Content -Path $path -Raw -Encoding UTF8
        $snippets = @(Get-MarkdownPowerShellCodeBlocks -Content $content)
        $relative = Get-RepoRelativePath -RepoRoot $RepoRoot -Path $path

        $snippetIndex = 0
        foreach ($snippet in $snippets) {
            $snippetIndex++
            $snippetsToValidate.Add([PSCustomObject]@{
                    relative_path = $relative
                    snippet_index = $snippetIndex
                    instruction = $snippet
                }) | Out-Null
        }
    }

    if ($snippetsToValidate.Count -eq 0) {
        $Checks.Add((New-CheckResult -Name 'powershell-instruction-contract' -Passed $true -Messages @('No powershell code blocks found in changed markdown files.')))
        return
    }

    $validatorPath = Join-Path $RepoRoot '.github/agents/preflight-powershell-instruction.ps1'
    if (-not (Test-Path -Path $validatorPath)) {
        $messages.Add("Missing validator script: $(Get-RepoRelativePath -RepoRoot $RepoRoot -Path $validatorPath)") | Out-Null
        $Checks.Add((New-CheckResult -Name 'powershell-instruction-contract' -Passed $false -Messages $messages))
        return
    }

    foreach ($entry in $snippetsToValidate) {
        $validatorOutput = & $validatorPath -InstructionText $entry.instruction -EmitJson -NoFailOnIssues 2>&1
        $validatorExitCode = if ($null -ne $LASTEXITCODE) { $LASTEXITCODE } else { 0 }

        if ($validatorExitCode -ne 0) {
            $preview = [string]::Join(' | ', @($validatorOutput | ForEach-Object { $_.ToString() } | Select-Object -First 3))
            if ([string]::IsNullOrWhiteSpace($preview)) {
                $preview = 'validator returned non-zero exit code without output'
            }

            $messages.Add("$($entry.relative_path) [powershell block #$($entry.snippet_index)]: validator runtime failure: $preview") | Out-Null
            continue
        }

        $jsonText = [string]::Join("`n", @($validatorOutput | ForEach-Object { $_.ToString() }))
        $validationSummary = $null

        try {
            $validationSummary = $jsonText | ConvertFrom-Json -ErrorAction Stop
        }
        catch {
            $messages.Add("$($entry.relative_path) [powershell block #$($entry.snippet_index)]: validator returned invalid JSON.") | Out-Null
            continue
        }

        if (-not [bool]$validationSummary.succeeded) {
            $failedMessages = @($validationSummary.messages | Where-Object { $_ -like 'FAIL:*' })
            $detail = if ($failedMessages.Count -gt 0) { [string]::Join(' | ', $failedMessages) } else { [string]$validationSummary.message }
            if ([string]::IsNullOrWhiteSpace($detail)) {
                $detail = 'snippet is not compliant with powershell instruction contract'
            }

            $messages.Add("$($entry.relative_path) [powershell block #$($entry.snippet_index)]: $detail") | Out-Null
        }
    }

    $Checks.Add((New-CheckResult -Name 'powershell-instruction-contract' -Passed ($messages.Count -eq 0) -Messages $messages))
}

function Get-DocumentationComplexityInfo {
    param(
        [string]$RepoRoot,
        [string]$Path
    )

    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -Path $Path)) {
        return $null
    }

    $fileName = [System.IO.Path]::GetFileName($Path)
    $docType = ''
    $maxGreenPhysical = 0
    $maxGreenLogical = 0
    $maxYellowPhysical = 0
    $maxYellowLogical = 0

    if ($fileName.ToLowerInvariant().EndsWith('.agent.md')) {
        $docType = 'agent.md'
        $maxGreenPhysical = 120
        $maxGreenLogical = 75
        $maxYellowPhysical = 160
        $maxYellowLogical = 110
    }
    elseif ($fileName -ieq 'SKILL.md') {
        $docType = 'SKILL.md'
        $maxGreenPhysical = 180
        $maxGreenLogical = 110
        $maxYellowPhysical = 240
        $maxYellowLogical = 160
    }
    else {
        return $null
    }

    $lines = @(Get-Content -Path $Path -Encoding UTF8)
    $physicalLoc = [int]$lines.Count
    $logicalLoc = [int]@(
        $lines | Where-Object {
            if ([string]::IsNullOrWhiteSpace($_)) {
                return $false
            }

            $trimmed = $_.Trim()
            return -not ($trimmed.StartsWith('#') -or $trimmed.StartsWith('-') -or $trimmed.StartsWith('*'))
        }
    ).Count

    $severity = 'green'
    if ($physicalLoc -gt $maxYellowPhysical -or $logicalLoc -gt $maxYellowLogical) {
        $severity = 'red'
    }
    elseif ($physicalLoc -gt $maxGreenPhysical -or $logicalLoc -gt $maxGreenLogical) {
        $severity = 'yellow'
    }

    return [PSCustomObject]@{
        path = Get-RepoRelativePath -RepoRoot $RepoRoot -Path $Path
        doc_type = $docType
        physical_loc = $physicalLoc
        logical_loc = $logicalLoc
        severity = $severity
        max_green_physical = $maxGreenPhysical
        max_green_logical = $maxGreenLogical
        max_yellow_physical = $maxYellowPhysical
        max_yellow_logical = $maxYellowLogical
    }
}

function Add-ComplexityThresholdChecks {
    param(
        [System.Collections.Generic.List[object]]$Checks,
        [string]$RepoRoot,
        [string[]]$ResolvedPaths
    )

    $candidatePaths = @(
        $ResolvedPaths | Where-Object {
            if ($_ -eq $null -or $_ -isnot [string] -or [string]::IsNullOrWhiteSpace($_)) {
                return $false
            }

            $fileName = [System.IO.Path]::GetFileName($_)
            return $fileName.ToLowerInvariant().EndsWith('.agent.md') -or $fileName -ieq 'SKILL.md'
        }
    )

    if ($candidatePaths.Count -eq 0) {
        return
    }

    $messages = New-Object System.Collections.Generic.List[string]
    $redCount = 0

    foreach ($path in $candidatePaths) {
        $complexity = Get-DocumentationComplexityInfo -RepoRoot $RepoRoot -Path $path
        if ($null -eq $complexity) {
            continue
        }

        if ($complexity.severity -eq 'red') {
            $redCount += 1
            $messages.Add("RED $($complexity.path): $($complexity.doc_type) physical_loc=$($complexity.physical_loc), logical_loc=$($complexity.logical_loc), threshold >$($complexity.max_yellow_physical) or >$($complexity.max_yellow_logical).") | Out-Null
            continue
        }

        if ($complexity.severity -eq 'yellow') {
            $messages.Add("YELLOW $($complexity.path): $($complexity.doc_type) physical_loc=$($complexity.physical_loc), logical_loc=$($complexity.logical_loc), yellow range over $($complexity.max_green_physical)/$($complexity.max_green_logical).") | Out-Null
        }
    }

    if ($messages.Count -eq 0) {
        $messages.Add('All changed agent/skill files are green.') | Out-Null
    }

    $Checks.Add((New-CheckResult -Name 'complexity-thresholds' -Passed ($redCount -eq 0) -Messages $messages))
}

function Add-CoreSkillsLanguageCheck {
    param(
        [System.Collections.Generic.List[object]]$Checks,
        [string]$RepoRoot
    )

    $skillsRoot = Join-Path $RepoRoot '.github/skills'
    if (-not (Test-Path $skillsRoot)) {
        return
    }

    $polishPattern = '[\u0105\u0107\u0119\u0142\u0144\u00F3\u015B\u017A\u017C\u0104\u0106\u0118\u0141\u0143\u00D3\u015A\u0179\u017B]'
    $messages = New-Object System.Collections.Generic.List[string]

    $skillFiles = @(Get-ChildItem -Path $skillsRoot -Recurse -Filter 'SKILL.md' -File)
    foreach ($file in $skillFiles) {
        $relative = $file.FullName.Replace($RepoRoot, '').TrimStart('\').TrimStart('/')
        $lines = @(Get-Content -Path $file.FullName -Encoding UTF8)
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ([System.Text.RegularExpressions.Regex]::IsMatch($lines[$i], $polishPattern)) {
                $messages.Add("${relative}:$($i + 1) contains Polish characters: $($lines[$i].Trim())") | Out-Null
            }
        }
    }

    $Checks.Add((New-CheckResult -Name 'core-skills-language' -Passed ($messages.Count -eq 0) -Messages $messages))
}

function Add-TechnologyChecks {
    param(
        [System.Collections.Generic.List[object]]$Checks,
        [string]$RepoRoot,
        [string[]]$ResolvedPaths
    )

    if ([int](($ResolvedPaths | Measure-Object).Count) -eq 0) {
        return
    }

    Add-PowerShellSyntaxChecks -Checks $Checks -RepoRoot $RepoRoot -ResolvedPaths $ResolvedPaths
    Add-PythonSyntaxChecks -Checks $Checks -RepoRoot $RepoRoot -ResolvedPaths $ResolvedPaths
    Add-DotNetBuildChecks -Checks $Checks -RepoRoot $RepoRoot -ResolvedPaths $ResolvedPaths
    Add-FrontendLintChecks -Checks $Checks -RepoRoot $RepoRoot -ResolvedPaths $ResolvedPaths
    Add-PowerShellInstructionContractChecks -Checks $Checks -RepoRoot $RepoRoot -ResolvedPaths $ResolvedPaths
    Add-ComplexityThresholdChecks -Checks $Checks -RepoRoot $RepoRoot -ResolvedPaths $ResolvedPaths
    Add-CoreSkillsLanguageCheck -Checks $Checks -RepoRoot $RepoRoot
}