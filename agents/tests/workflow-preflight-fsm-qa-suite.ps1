Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'workflow-preflight.ps1 FSM acceptance and QA guards' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'workflow-preflight.test-support.ps1')
    }

    It 'passes fsm-config-static check when acceptance and qa continuity contracts are valid' {
        Push-Location $TestDrive
        try {
            Initialize-WorkflowPreflightContractArtifacts -WorkflowFsmJson (New-WorkflowFsmJson)

            $result = Invoke-WorkflowPreflightJson -NoFailOnIssues
            $fsmCheck = $result.checks | Where-Object { $_.name -eq 'fsm-config-static' }

            $fsmCheck.passed | Should -Be $true
        }
        finally {
            Pop-Location
        }
    }

    It 'fails fsm-config-static check when acceptance feedback routing rule is invalid' {
        Push-Location $TestDrive
        try {
            Initialize-WorkflowPreflightContractArtifacts -WorkflowFsmJson (New-WorkflowFsmJson -FeedbackRoutingRule 'custom_route')

            $result = Invoke-WorkflowPreflightJson -NoFailOnIssues
            $fsmCheck = $result.checks | Where-Object { $_.name -eq 'fsm-config-static' }

            $fsmCheck.passed | Should -Be $false
            (@($fsmCheck.messages) -join ' ') | Should -Match 'acceptance_contract.feedback_routing_rule'
        }
        finally {
            Pop-Location
        }
    }

    It 'fails fsm-config-static check when qa continuity checkpoint is not required' {
        Push-Location $TestDrive
        try {
            Initialize-WorkflowPreflightContractArtifacts -WorkflowFsmJson (New-WorkflowFsmJson -CheckpointRequired $false)

            $result = Invoke-WorkflowPreflightJson -NoFailOnIssues
            $fsmCheck = $result.checks | Where-Object { $_.name -eq 'fsm-config-static' }

            $fsmCheck.passed | Should -Be $false
            (@($fsmCheck.messages) -join ' ') | Should -Match 'qa_continuity_contract.checkpoint_required'
        }
        finally {
            Pop-Location
        }
    }
}