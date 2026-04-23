Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function New-DefaultPath {
    param(
        [string]$Prefix,
        [string]$Suffix
    )

    $fileName = '{0}_{1}{2}' -f $Prefix, ([guid]::NewGuid().ToString('N')), $Suffix
    return Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath $fileName
}

function Read-JsonFile {
    param(
        [string]$Path
    )

    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -Path $Path)) {
        return $null
    }

    $raw = Get-Content -Path $Path -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($raw)) {
        return $null
    }

    return ($raw | ConvertFrom-Json)
}

function Resolve-ScriptBlockText {
    param(
        [string]$InlineText,
        [string]$FilePath,
        [object]$Payload
    )

    if (-not [string]::IsNullOrWhiteSpace($InlineText)) {
        return $InlineText
    }

    if (-not [string]::IsNullOrWhiteSpace($FilePath)) {
        if (-not (Test-Path -Path $FilePath)) {
            throw "ScriptBlockFile not found: $FilePath"
        }

        return (Get-Content -Path $FilePath -Raw -Encoding UTF8)
    }

    if ($null -ne $Payload -and $null -ne $Payload.PSObject.Properties['script_block_text']) {
        $payloadText = [string]$Payload.script_block_text
        if (-not [string]::IsNullOrWhiteSpace($payloadText)) {
            return $payloadText
        }
    }

    throw 'Script block source is required. Provide -ScriptBlockText or -ScriptBlockFile, or include script_block_text in payload JSON.'
}

function New-AsciiBar {
    param(
        [double]$Percent,
        [int]$Width = 10
    )

    $normalized = $Percent
    if ($normalized -lt 0) { $normalized = 0 }
    if ($normalized -gt 100) { $normalized = 100 }

    $filled = [int][Math]::Round(($normalized / 100.0) * $Width)
    if ($filled -lt 0) { $filled = 0 }
    if ($filled -gt $Width) { $filled = $Width }

    $empty = $Width - $filled
    return ('[' + ('#' * $filled) + ('.' * $empty) + ']')
}
