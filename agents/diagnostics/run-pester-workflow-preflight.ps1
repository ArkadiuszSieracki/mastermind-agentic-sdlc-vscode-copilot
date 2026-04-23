try {
    $scriptPath = 'c:\Repos\MartousHome\.github\agents\tests\workflow-preflight.Tests.ps1'
    $pesterModule = Get-Module -Name Pester -ListAvailable | Sort-Object Version -Descending | Select-Object -First 1
    if ($null -eq $pesterModule) { throw 'Pester module not found' }
    Import-Module ($pesterModule.ModuleBase + '\Pester.psd1') -Force -ErrorAction Stop
    $results = Invoke-Pester -Path $scriptPath -PassThru
    $passed = $results.PassedCount
    $failed = $results.FailedCount
    $total = $results.TotalCount
    if ($failed -gt 0) {
        $failedTests = $results.Failed | ForEach-Object { $_.Name + ': ' + ($_.ErrorRecord | Select-Object -First 1).Exception.Message }
        $failMsg = $failedTests -join ' | '
        [PSCustomObject]@{ status = 'fail'; succeeded = $false; message = "$passed/$total passed. FAILED: $failMsg"; error_type = ''; error_message = ''; duration_ms = 0 } | ConvertTo-Json
    } else {
        [PSCustomObject]@{ status = 'pass'; succeeded = $true; message = "$passed/$total tests passed"; error_type = ''; error_message = ''; duration_ms = 0 } | ConvertTo-Json
    }
} catch {
    [PSCustomObject]@{ status = 'error'; succeeded = $false; message = 'Exception'; error_type = $_.Exception.GetType().Name; error_message = $_.Exception.Message; duration_ms = 0 } | ConvertTo-Json
} finally {}
