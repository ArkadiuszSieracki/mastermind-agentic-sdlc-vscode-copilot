Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'workflow-preflight.ps1 FSM PowerShell contract guards' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'workflow-preflight.test-support.ps1')
    }

    It 'passes fsm-config-static check when powershell_execution_contract is valid' {
        Push-Location $TestDrive
        try {
            Initialize-WorkflowPreflightContractArtifacts -WorkflowFsmJson (New-WorkflowFsmJson)

            $result = Invoke-WorkflowPreflightJson -NoFailOnIssues
            ($result.checks | Where-Object { $_.name -eq 'fsm-config-static' }).passed | Should -Be $true
        }
        finally {
            Pop-Location
        }
    }

    It 'fails fsm-config-static check when powershell_execution_contract is missing' {
        Push-Location $TestDrive
        try {
            $fsmJson = New-WorkflowFsmJson | ConvertFrom-Json
            $fsmJson.PSObject.Properties.Remove('powershell_execution_contract')
            Initialize-WorkflowPreflightContractArtifacts -WorkflowFsmJson ($fsmJson | ConvertTo-Json -Depth 8)

            $result = Invoke-WorkflowPreflightJson -NoFailOnIssues
            $fsmCheck = $result.checks | Where-Object { $_.name -eq 'fsm-config-static' }

            $fsmCheck.passed | Should -Be $false
            (@($fsmCheck.messages) -join ' ') | Should -Match 'powershell_execution_contract'
        }
        finally {
            Pop-Location
        }
    }

    It 'fails fsm-config-static check when forbid_inline_powershell_execution is false' {
        Push-Location $TestDrive
        try {
            $contract = @{ require_preflight_before_instruction = $true; require_isolated_runner = $true; isolated_runner_default_mode = 'detached'; forbid_inline_powershell_execution = $false; required_preflight_path = '.github/agents/preflight-powershell-instruction.ps1'; required_runner_path = '.github/agents/invoke-isolated-powershell.ps1'; require_result_and_log_artifacts = $true; required_summary_fields = @('status', 'succeeded', 'message', 'error_type', 'error_message', 'duration_ms') }
            Initialize-WorkflowPreflightContractArtifacts -WorkflowFsmJson (New-WorkflowFsmJson -PowershellExecutionContract $contract)

            $result = Invoke-WorkflowPreflightJson -NoFailOnIssues
            $fsmCheck = $result.checks | Where-Object { $_.name -eq 'fsm-config-static' }

            $fsmCheck.passed | Should -Be $false
            (@($fsmCheck.messages) -join ' ') | Should -Match 'forbid_inline_powershell_execution'
        }
        finally {
            Pop-Location
        }
    }

    It 'fails fsm-config-static check when isolated_runner_default_mode is direct' {
        Push-Location $TestDrive
        try {
            $contract = @{ require_preflight_before_instruction = $true; require_isolated_runner = $true; isolated_runner_default_mode = 'direct'; forbid_inline_powershell_execution = $true; required_preflight_path = '.github/agents/preflight-powershell-instruction.ps1'; required_runner_path = '.github/agents/invoke-isolated-powershell.ps1'; require_result_and_log_artifacts = $true; required_summary_fields = @('status', 'succeeded', 'message', 'error_type', 'error_message', 'duration_ms') }
            Initialize-WorkflowPreflightContractArtifacts -WorkflowFsmJson (New-WorkflowFsmJson -PowershellExecutionContract $contract)

            $result = Invoke-WorkflowPreflightJson -NoFailOnIssues
            $fsmCheck = $result.checks | Where-Object { $_.name -eq 'fsm-config-static' }

            $fsmCheck.passed | Should -Be $false
            (@($fsmCheck.messages) -join ' ') | Should -Match 'isolated_runner_default_mode'
        }
        finally {
            Pop-Location
        }
    }

    It 'fails fsm-config-static check when runner path is incorrect' {
        Push-Location $TestDrive
        try {
            $contract = @{ require_preflight_before_instruction = $true; require_isolated_runner = $true; isolated_runner_default_mode = 'detached'; forbid_inline_powershell_execution = $true; required_preflight_path = '.github/agents/preflight-powershell-instruction.ps1'; required_runner_path = '.github/agents/wrong-runner.ps1'; require_result_and_log_artifacts = $true; required_summary_fields = @('status', 'succeeded', 'message', 'error_type', 'error_message', 'duration_ms') }
            Initialize-WorkflowPreflightContractArtifacts -WorkflowFsmJson (New-WorkflowFsmJson -PowershellExecutionContract $contract)

            $result = Invoke-WorkflowPreflightJson -NoFailOnIssues
            $fsmCheck = $result.checks | Where-Object { $_.name -eq 'fsm-config-static' }

            $fsmCheck.passed | Should -Be $false
            (@($fsmCheck.messages) -join ' ') | Should -Match 'required_runner_path'
        }
        finally {
            Pop-Location
        }
    }
}