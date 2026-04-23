Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function New-PolishWorkflowDocs {
    param([hashtable]$Data)

    return @{
        languageIndex = @(
            '# Dokumentacja Workflow (PL)',
            '',
            "Aktualizacja: $($Data.Date)",
            '',
            "- Domena: [$($Data.DomainSlug)](./$($Data.DomainSlug)/README.md)",
            "- Iteracja: [$($Data.IterationSlug)](./$($Data.DomainSlug)/$($Data.IterationSlug)/README.md)"
        )
        domainIndex = @(
            "# Dokumentacja Domeny $($Data.Domain)",
            '',
            "Aktualizacja: $($Data.Date)",
            '',
            "- Ostatnia iteracja: [$($Data.IterationSlug)](./$($Data.IterationSlug)/README.md)"
        )
        iterationIndex = @(
            "# Dokumentacja Iteracji $($Data.IterationId)",
            '',
            "Data: $($Data.Date)",
            "Domena: $($Data.Domain)",
            '',
            '## Zawartosc',
            '',
            '- [Przewodnik uzytkownika](./user-guide.md)',
            '- [Use cases](./use-cases.md)',
            '- [Operacje i gate](./operations.md)',
            '- [Fazy workflow](./workflow-phases.md)'
        )
        userGuide = @(
            '# Przewodnik Uzytkownika',
            '',
            "Iteracja: $($Data.IterationId)",
            "Domena: $($Data.Domain)",
            '',
            '## Co zostalo dostarczone',
            '',
            "- Podsumowanie iteracji: $($Data.ShortReport)",
            "- Glowny obszar tarcia: $($Data.Friction)",
            "- Kolejny krok: $($Data.NextImprovement)",
            '',
            '## Jak uzywac',
            '',
            '1. Wykonuj zapytania RAG z ustawiona faza: analysis / implementation / review.',
            '2. Rejestruj turny rozmowy do workflow-chat-log.jsonl (skrypt log-workflow-chat-turn.ps1).',
            '3. Zamykaj iteracje przez log-workflow-metrics.ps1 (to uruchamia gate i odswiezenie RAG).',
            '',
            '## Skrocony status metryk',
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
            "Iteracja: $($Data.IterationId)",
            "Domena: $($Data.Domain)",
            '',
            '## UC-01 Analiza zadania',
            '',
            'Aktor: Developer',
            'Cel: Zrozumiec zmiane i ograniczyc ryzyko reworku.',
            'Sciezka podstawowa:',
            '1. Wywolaj query-rag-graph.ps1 z WorkflowPhase=analysis.',
            '2. Przejrzyj decyzje i powiazane feature/file w grafie.',
            '3. Potwierdz scope i kryteria done.',
            '',
            '## UC-02 Implementacja',
            '',
            'Aktor: Developer',
            'Cel: Wprowadzic zmiane zgodnie z domena i testami.',
            'Sciezka podstawowa:',
            '1. Wywolaj query-rag-graph.ps1 z WorkflowPhase=implementation.',
            '2. Zrob split duzych plikow i dodaj testy BDD.',
            '3. Loguj kluczowe turny do workflow-chat-log.jsonl.',
            '',
            '## UC-03 Review i finalize',
            '',
            'Aktor: Reviewer',
            'Cel: Potwierdzic jakosc i domknac iteracje.',
            'Sciezka podstawowa:',
            '1. Wywolaj query-rag-graph.ps1 z WorkflowPhase=review.',
            '2. Uruchom testy i preflight.',
            '3. Uruchom log-workflow-metrics.ps1 (gate + incremental RAG refresh + dokumentacja).',
            '',
            '## UC-04 Audyt decyzji krok-po-kroku',
            '',
            'Aktor: Reviewer / PM',
            'Cel: Odtworzyc przebieg decyzji.',
            'Sciezka podstawowa:',
            '1. Odczytaj nody conversation_turn w grafie.',
            '2. Powiaz turny z iteracja i domena.',
            '3. Zweryfikuj zgodnosc decyzji z wynikami metryk.'
        )
        operations = @(
            '# Operacje i Gate',
            '',
            "Iteracja: $($Data.IterationId)",
            "Domena: $($Data.Domain)",
            '',
            '## Wymagane gate na finalize',
            '',
            '- Pokrycie kategorii wiedzy: code / decision / chat / stats.',
            '- Pokrycie faz RAG: analysis / implementation / review.',
            '- Odswiezenie grafu RAG incremental po finalize.',
            '- Wygenerowanie dokumentacji markdown dla iteracji.'
        )
        workflowPhases = @(
            '# Fazy Workflow',
            '',
            "Iteracja: $($Data.IterationId)",
            "Domena: $($Data.Domain)",
            '',
            '## analysis',
            '',
            'Cel: zebranie kontekstu i ograniczenie ryzyka zmian.',
            '',
            '## implementation',
            '',
            'Cel: wdrozenie zmian i testow zgodnie z granicami domeny.',
            '',
            '## review',
            '',
            'Cel: walidacja wynikow, quality gate i finalize iteracji.'
        )
    }
}
