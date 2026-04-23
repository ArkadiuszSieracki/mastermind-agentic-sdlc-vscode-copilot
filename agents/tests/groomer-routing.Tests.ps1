Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'groomer routing for deterministic reporting prompts' {
    BeforeAll {
        $orchestratorPath = 'c:\Repos\MartousHome\.github\agents\domain-orchestrator.agent.md'
        $promptPath = 'c:\Repos\MartousHome\.github\prompts\report-rag-trend-history.prompt.md'
    }

    It 'documents the deterministic read-only exception in the domain orchestrator' {
        $content = Get-Content -Path $orchestratorPath -Raw

        $content | Should -Match 'deterministic and read-only'
        $content | Should -Match 'single-script lub single-command reporting, bez implementacji kodu, bez zmian w plikach, bez planowania/refaktoru oraz tylko odczyt/raport/status/telemetria'
        $content | Should -Match 'pomin Expert Groomer i przejdz bezposrednio do wykonania skryptu/komendy po lekkim checku Scope Mapper'
    }

    It 'explicitly skips Expert Groomer in the RAG trend history prompt' {
        $content = Get-Content -Path $promptPath -Raw

        $content | Should -Match 'This prompt is deterministic and read-only'
        $content | Should -Match 'Do not launch Expert Groomer\. Execute the specified script directly and return the report\.'
    }
}