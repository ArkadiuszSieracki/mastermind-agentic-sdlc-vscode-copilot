Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function New-EnglishWorkflowDocs {
    param([hashtable]$Data)

    return @{
        languageIndex = @(
            '# Workflow Documentation (EN)',
            '',
            "Updated: $($Data.Date)",
            '',
            "- Domain: [$($Data.DomainSlug)](./$($Data.DomainSlug)/README.md)",
            "- Iteration: [$($Data.IterationSlug)](./$($Data.DomainSlug)/$($Data.IterationSlug)/README.md)"
        )
        domainIndex = @(
            "# Domain Documentation: $($Data.Domain)",
            '',
            "Updated: $($Data.Date)",
            '',
            "- Latest iteration: [$($Data.IterationSlug)](./$($Data.IterationSlug)/README.md)"
        )
        iterationIndex = @(
            "# Iteration Documentation: $($Data.IterationId)",
            '',
            "Date: $($Data.Date)",
            "Domain: $($Data.Domain)",
            '',
            '## Contents',
            '',
            '- [User Guide](./user-guide.md)',
            '- [Use Cases](./use-cases.md)',
            '- [Operations and gates](./operations.md)',
            '- [Workflow phases](./workflow-phases.md)'
        )
        userGuide = @(
            '# User Guide',
            '',
            "Iteration: $($Data.IterationId)",
            "Domain: $($Data.Domain)",
            '',
            '## What Was Delivered',
            '',
            "- Iteration summary: $($Data.ShortReport)",
            "- Main friction area: $($Data.Friction)",
            "- Next improvement: $($Data.NextImprovement)",
            '',
            '## How To Use',
            '',
            '1. Run RAG queries with workflow phase set to: analysis / implementation / review.',
            '2. Log key conversation turns to workflow-chat-log.jsonl (log-workflow-chat-turn.ps1 script).',
            '3. Finalize iteration with log-workflow-metrics.ps1 (this runs gates and RAG refresh).',
            '',
            '## Metrics Snapshot',
            '',
            "- WFI: $($Data.Metrics.wfi)",
            "- VPR: $($Data.Metrics.vpr)",
            "- FPY: $($Data.Metrics.fpy)",
            "- PFR: $($Data.Metrics.pfr)",
            "- SRR: $($Data.Metrics.srr)"
        )
        useCases = @(
            '# Use Cases',
            '',
            "Iteration: $($Data.IterationId)",
            "Domain: $($Data.Domain)",
            '',
            '## UC-01 Task Analysis',
            '',
            'Actor: Developer',
            'Goal: understand the change and reduce rework risk.',
            'Main flow:',
            '1. Run query-rag-graph.ps1 with WorkflowPhase=analysis.',
            '2. Review decisions and related feature/file nodes in the graph.',
            '3. Confirm scope and done criteria.',
            '',
            '## UC-02 Implementation',
            '',
            'Actor: Developer',
            'Goal: implement changes according to domain boundaries and tests.',
            'Main flow:',
            '1. Run query-rag-graph.ps1 with WorkflowPhase=implementation.',
            '2. Split large files and add BDD tests.',
            '3. Log key turns to workflow-chat-log.jsonl.',
            '',
            '## UC-03 Review and Finalize',
            '',
            'Actor: Reviewer',
            'Goal: confirm quality and close iteration.',
            'Main flow:',
            '1. Run query-rag-graph.ps1 with WorkflowPhase=review.',
            '2. Run tests and preflight checks.',
            '3. Run log-workflow-metrics.ps1 (gates + incremental RAG refresh + docs).',
            '',
            '## UC-04 Decision Audit',
            '',
            'Actor: Reviewer / PM',
            'Goal: reconstruct the decision process step-by-step.',
            'Main flow:',
            '1. Read conversation_turn nodes in the graph.',
            '2. Link turns to iteration and domain.',
            '3. Verify decision consistency with metrics.'
        )
        operations = @(
            '# Operations and Gates',
            '',
            "Iteration: $($Data.IterationId)",
            "Domain: $($Data.Domain)",
            '',
            '## Required Finalization Gates',
            '',
            '- Knowledge category coverage: code / decision / chat / stats.',
            '- RAG workflow phase coverage: analysis / implementation / review.',
            '- Incremental RAG graph refresh after finalize.',
            '- Markdown documentation generated for the iteration.'
        )
        workflowPhases = @(
            '# Workflow Phases',
            '',
            "Iteration: $($Data.IterationId)",
            "Domain: $($Data.Domain)",
            '',
            '## analysis',
            '',
            'Goal: gather context and reduce implementation risk.',
            '',
            '## implementation',
            '',
            'Goal: implement the change and tests within domain boundaries.',
            '',
            '## review',
            '',
            'Goal: validate results, pass quality gates, and finalize the iteration.'
        )
    }
}
