[CmdletBinding(DefaultParameterSetName = 'Text')]
param(
    [Parameter(ParameterSetName = 'Text')]
    [string]$InstructionText,

    [Parameter(ParameterSetName = 'File')]
    [string]$InstructionFile,

    [switch]$EmitJson,
    [switch]$NoFailOnIssues
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$startedAt = Get-Date
$messages = New-Object System.Collections.Generic.List[string]
$errorType = ''
$errorMessage = ''
$status = 'fail'
$succeeded = $false
$summaryMessage = 'Validation failed.'

function Add-ValidationResult {
    param(
        [bool]$Passed,
        [string]$PassMessage,
        [string]$FailMessage
    )

    if ($Passed) {
        $messages.Add("PASS: $PassMessage") | Out-Null
    }
    else {
        $messages.Add("FAIL: $FailMessage") | Out-Null
    }
}

function Get-InstructionParseResult {
    param(
        [string]$Text
    )

    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput(
        $Text,
        [ref]$tokens,
        [ref]$parseErrors
    )

    return [PSCustomObject]@{
        ast = $ast
        parse_errors = @($parseErrors)
    }
}

function Test-BlockContainsForbiddenTerminator {
    param(
        [System.Management.Automation.Language.StatementBlockAst]$Block
    )

    if ($null -eq $Block) {
        return $false
    }

    $forbiddenNodes = @($Block.FindAll({
                param($node)

                if ($node -is [System.Management.Automation.Language.ThrowStatementAst]) {
                    return $true
                }

                if ($node -is [System.Management.Automation.Language.ExitStatementAst]) {
                    return $true
                }

                if ($node -is [System.Management.Automation.Language.CommandAst]) {
                    $commandName = $node.GetCommandName()
                    if ($null -ne $commandName -and $commandName.Equals('exit', [System.StringComparison]::OrdinalIgnoreCase)) {
                        return $true
                    }
                }

                return $false
            }, $true))

    return $forbiddenNodes.Count -gt 0
}

function Test-FinallyContainsSummaryEmission {
    param(
        [System.Management.Automation.Language.StatementBlockAst]$FinallyBlock
    )

    if ($null -eq $FinallyBlock) {
        return $false
    }

    $commandNames = New-Object System.Collections.Generic.List[string]
    $commandNodes = @($FinallyBlock.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true))

    foreach ($commandNode in $commandNodes) {
        $commandName = $commandNode.GetCommandName()
        if (-not [string]::IsNullOrWhiteSpace($commandName)) {
            $commandNames.Add($commandName) | Out-Null
        }
    }

    $hasConvertToJson = @($commandNames | Where-Object { $_.Equals('ConvertTo-Json', [System.StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
    $hasWriteOutput = @($commandNames | Where-Object { $_.Equals('Write-Output', [System.StringComparison]::OrdinalIgnoreCase) }).Count -gt 0

    return ($hasConvertToJson -and $hasWriteOutput)
}

function Test-ContainsRequiredSummaryHashtable {
    param(
        [System.Management.Automation.Language.Ast]$Ast,
        [string[]]$RequiredKeys
    )

    $hashtableNodes = @($Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.HashtableAst] }, $true))
    foreach ($hashtableNode in $hashtableNodes) {
        $keyNames = New-Object System.Collections.Generic.List[string]

        foreach ($pair in @($hashtableNode.KeyValuePairs)) {
            $keyAst = $pair.Item1
            if ($keyAst -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                $keyNames.Add([string]$keyAst.Value) | Out-Null
                continue
            }

            if ($keyAst -is [System.Management.Automation.Language.ConstantExpressionAst] -and $keyAst.Value -is [string]) {
                $keyNames.Add([string]$keyAst.Value) | Out-Null
            }
        }

        $allPresent = $true
        foreach ($requiredKey in $RequiredKeys) {
            $present = @($keyNames | Where-Object { $_.Equals($requiredKey, [System.StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
            if (-not $present) {
                $allPresent = $false
                break
            }
        }

        if ($allPresent) {
            return $true
        }
    }

    return $false
}

try {
    $textToValidate = ''

    if ($PSCmdlet.ParameterSetName -eq 'Text') {
        if ([string]::IsNullOrWhiteSpace($InstructionText)) { throw 'InstructionText is required and must not be empty when validating inline text.' }
        $textToValidate = $InstructionText
    }
    else {
        if ([string]::IsNullOrWhiteSpace($InstructionFile)) { throw 'InstructionFile is required and must not be empty when validating from file.' }
        if (-not (Test-Path -Path $InstructionFile)) {
            throw "Instruction file not found: $InstructionFile"
        }

        $textToValidate = Get-Content -Path $InstructionFile -Raw -Encoding UTF8
    }

    if ([string]::IsNullOrWhiteSpace($textToValidate)) {
        throw 'Instruction text is empty.'
    }

    $parseResult = Get-InstructionParseResult -Text $textToValidate
    $instructionAst = $parseResult.ast
    $parseErrors = @($parseResult.parse_errors)

    $hasParseErrors = $parseErrors.Count -gt 0
    Add-ValidationResult -Passed (-not $hasParseErrors) -PassMessage 'AST parse completed without errors.' -FailMessage 'AST parse errors detected.'
    foreach ($parseError in $parseErrors) {
        $messages.Add("FAIL: Parse error: $($parseError.Message)") | Out-Null
    }

    $tryStatements = @($instructionAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.TryStatementAst] }, $true))
    $hasTry = $tryStatements.Count -gt 0
    $hasCatch = @($tryStatements | Where-Object { @($_.CatchClauses).Count -gt 0 }).Count -gt 0
    $hasFinally = @($tryStatements | Where-Object { $null -ne $_.Finally }).Count -gt 0

    Add-ValidationResult -Passed $hasTry -PassMessage 'Contains try block.' -FailMessage 'Missing try block.'
    Add-ValidationResult -Passed $hasCatch -PassMessage 'Contains catch block.' -FailMessage 'Missing catch block.'
    Add-ValidationResult -Passed $hasFinally -PassMessage 'Contains finally block.' -FailMessage 'Missing finally block.'

    $compliantTryStatements = @($tryStatements | Where-Object { @($_.CatchClauses).Count -gt 0 -and $null -ne $_.Finally })

    $hasCompliantTryCatchFinally = $compliantTryStatements.Count -gt 0
    Add-ValidationResult -Passed $hasCompliantTryCatchFinally -PassMessage 'Contains at least one try with catch and finally.' -FailMessage 'Missing required try/catch/finally structure.'

    $catchBlocks = New-Object System.Collections.Generic.List[System.Management.Automation.Language.StatementBlockAst]
    $finallyBlocks = New-Object System.Collections.Generic.List[System.Management.Automation.Language.StatementBlockAst]

    foreach ($tryStatement in $tryStatements) {
        foreach ($catchClause in @($tryStatement.CatchClauses)) {
            if ($null -ne $catchClause.Body) {
                $catchBlocks.Add($catchClause.Body) | Out-Null
            }
        }

        if ($null -ne $tryStatement.Finally) {
            $finallyBlocks.Add($tryStatement.Finally) | Out-Null
        }
    }

    $catchContainsForbiddenTerminator = @($catchBlocks | Where-Object { Test-BlockContainsForbiddenTerminator -Block $_ }).Count -gt 0
    $finallyContainsForbiddenTerminator = @($finallyBlocks | Where-Object { Test-BlockContainsForbiddenTerminator -Block $_ }).Count -gt 0

    Add-ValidationResult -Passed (-not $catchContainsForbiddenTerminator) -PassMessage 'Catch blocks do not contain throw/exit.' -FailMessage 'Catch block contains forbidden throw or exit.'
    Add-ValidationResult -Passed (-not $finallyContainsForbiddenTerminator) -PassMessage 'Finally blocks do not contain throw/exit.' -FailMessage 'Finally block contains forbidden throw or exit.'

    $requiredSummaryFields = @(
        'status',
        'succeeded',
        'message',
        'error_type',
        'error_message',
        'duration_ms'
    )

    $hashtableNodes = @($instructionAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.HashtableAst] }, $true))
    $allDeclaredKeys = New-Object System.Collections.Generic.List[string]
    foreach ($hashtableNode in $hashtableNodes) {
        foreach ($pair in @($hashtableNode.KeyValuePairs)) {
            $keyAst = $pair.Item1
            if ($keyAst -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                $allDeclaredKeys.Add([string]$keyAst.Value) | Out-Null
                continue
            }

            if ($keyAst -is [System.Management.Automation.Language.ConstantExpressionAst] -and $keyAst.Value -is [string]) {
                $allDeclaredKeys.Add([string]$keyAst.Value) | Out-Null
            }
        }
    }

    foreach ($field in $requiredSummaryFields) {
        $hasField = @($allDeclaredKeys | Where-Object { $_.Equals($field, [System.StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
        Add-ValidationResult -Passed $hasField -PassMessage "Contains summary field '$field'." -FailMessage "Missing summary field '$field'."
    }

    $hasRequiredSummaryHashtable = Test-ContainsRequiredSummaryHashtable -Ast $instructionAst -RequiredKeys $requiredSummaryFields
    Add-ValidationResult -Passed $hasRequiredSummaryHashtable -PassMessage 'Contains hashtable with required summary keys.' -FailMessage 'Missing hashtable with required summary keys.'

    $hasFinallySummaryEmission = @($compliantTryStatements | Where-Object {
            Test-FinallyContainsSummaryEmission -FinallyBlock $_.Finally
        }).Count -gt 0
    Add-ValidationResult -Passed $hasFinallySummaryEmission -PassMessage 'Finally emits summary using ConvertTo-Json and Write-Output.' -FailMessage 'Finally must emit summary with ConvertTo-Json and Write-Output.'

    $failedCount = @($messages | Where-Object { $_ -like 'FAIL:*' }).Count
    if ($failedCount -eq 0) {
        $status = 'pass'
        $succeeded = $true
        $summaryMessage = 'Instruction satisfies powershell executor contract.'
    }
    else {
        $status = 'fail'
        $succeeded = $false
        $summaryMessage = "Instruction violates contract. Failed checks: $failedCount"
    }
}
catch {
    $status = 'fail'
    $succeeded = $false
    $summaryMessage = 'Validation crashed during preflight.'
    $errorType = $_.Exception.GetType().FullName
    $errorMessage = $_.Exception.Message
    $messages.Add("FAIL: Runtime validation error: $errorMessage") | Out-Null
}
finally {
    $durationMs = [int][Math]::Round(((Get-Date) - $startedAt).TotalMilliseconds)
    $summary = [PSCustomObject][ordered]@{
        status = $status
        succeeded = $succeeded
        message = $summaryMessage
        error_type = $errorType
        error_message = $errorMessage
        duration_ms = $durationMs
        messages = @($messages)
    }

    if ($EmitJson) {
        $summary | ConvertTo-Json -Depth 6
    }
    else {
        Write-Output ("[{0}] {1}" -f $summary.status.ToUpperInvariant(), $summary.message)
        foreach ($line in $summary.messages) {
            Write-Output (" - {0}" -f $line)
        }
    }

    if ((-not $summary.succeeded) -and (-not $NoFailOnIssues)) {
        exit 1
    }

    exit 0
}