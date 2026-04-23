# Agent Architecture (Hard Refactor)

Ten katalog zawiera neutralny, wielokrotnego uzytku zestaw agentow i skryptow workflow.

## Bootstrap Flow (New Project Initialization)

For a new repository taking `.github` core via subtree/template:

### Phase 1: Discovery (Language + Project Structure)

```powershell
# Step 1: Detect user language (or use environment)
powershell -NoProfile -ExecutionPolicy Bypass -File .github/agents/detect-user-language.ps1 -ProjectRoot . -Interactive

# Step 2: Extract project standards from existing copilot-instructions (if any)
powershell -NoProfile -ExecutionPolicy Bypass -File .github/agents/extract-instructions-context.ps1 -ProjectRoot .

# Step 3: Run bootstrap orchestrator (discovers stacks, generates .mastermind/)
powershell -NoProfile -ExecutionPolicy Bypass -File .github/agents/bootstrap-discovery.ps1 -ProjectRoot . -Interactive
```

### Phase 2: RAG Graph Build

```powershell
# Build RAG graph with detected project structure
powershell -NoProfile -ExecutionPolicy Bypass -File .github/agents/build-rag-graph.ps1 -ProjectRoot . -FullRebuild
```

### Phase 3: Validation

```powershell
# Validate .mastermind/ schema
powershell -NoProfile -ExecutionPolicy Bypass -File .github/agents/validate-mastermind-schema.ps1 -ProjectRoot .

# Validate subtree readiness (no project-specific files in .github)
powershell -NoProfile -ExecutionPolicy Bypass -File .github/agents/pre-subtree-sanity-gate.ps1 -ProjectRoot . -EmitJson
```

### Key Bootstrap Artifacts

Templates (`.github/agents/bootstrap-templates/`):

- `agent.template.md` — template for generating project-specific agents
- `SKILL.template.md` — template for generating project-specific skills
- `project-paths.json` — root/stack mapping template
- `standards.json` — project standards and language preferences
- `preflights.json` — validation profiles per stack

Generators (`.github/agents/generators/`):

- `generate-agent.ps1` — create localized agent stubs
- `generate-skill.ps1` — create localized skill stubs
- `generate-config.ps1` — create configuration files with substitutions

Helpers (`.github/agents/`):

- `detect-user-language.ps1` — language preference detection
- `extract-instructions-context.ps1` — parse existing standards/instructions
- `bootstrap-discovery.ps1` — main orchestrator
- `rag/rag-bootstrap-helpers.ps1` — utility functions for bootstrap
- `validate-mastermind-schema.ps1` — validate `.mastermind/` schema

### Result

After bootstrap, project has:

- `.mastermind/project-paths.json` — stack roots and domain structure
- `.mastermind/standards.json` — coding standards in user's language
- `.mastermind/agent-paths.json` — project-specific agent registry
- `.mastermind/agents/` — generated project-specific agents (localized)
- `.mastermind/skills/` — generated project-specific skills (localized)
- RAG graph built and ready for queries
- `.github/` clean and reusable for other projects

---

## Core Agenci (neutralni)

- Domain Implementer

## Agenci wyspecjalizowani

- Sync Publish Groomer (`sync-publish-groomer.agent.md`) - grooming synchronizacji artefaktow do subrepo/repo publikacyjnego (unit-of-work, commit-per-release, subtree/submodule).
- Dodatkowe agenty project-specific moga byc utrzymywane w `.mastermind/agents` zgodnie z `.mastermind/agent-paths.json`.

## Co zostalo usuniete

Usuniete zostaly agenty-duplikaty i agenty-checklistowe (warianty rownolegle), ktore powodowaly stage inflation i nie dodawaly proporcjonalnej wartosci wykonawczej.

## Skill-First Workflow

Reguly jakosci, slicing kontekstu, simplification taskow, UI/UX gate, docs/refactor gate sa realizowane przez skills:

- .github/skills/workflow-context-guard/SKILL.md
- .github/skills/workflow-task-simplification/SKILL.md
- .github/skills/workflow-ui-ux-gate/SKILL.md
- .github/skills/workflow-refactor-docs/SKILL.md
- .github/skills/split-refactor-quality/SKILL.md
- .github/skills/split-exemption-identification/SKILL.md
- .github/skills/workflow-metrics-telemetry/SKILL.md
- .github/skills/copilot-premium-usage-capture/SKILL.md
- .github/skills/workflow-security-gate/SKILL.md
- .github/skills/workflow-optimizer/SKILL.md
- .github/skills/expert-ml/SKILL.md

Skille project-specific moga byc utrzymywane w `.mastermind/skills` i sa traktowane jako rozszerzenie standardowego zestawu z `.github/skills`.

Playbook doboru skilli (sugestia, nie twarda polityka):

- .github/agents/skill-playbook.md

Mocowanie skryptow do skilli i pipeline (twardy gate):

- reguly: `.github/agents/script-anchoring-rules.json`
- walidator: `.github/agents/validate-script-anchoring.ps1`
- test gate: `.github/agents/tests/validate-script-anchoring.Tests.ps1`

## Pipeline

1. Scope Mapper
2. Expert Groomer (opcjonalnie)
3. Task breakdown (todo)
4. Plan Approval (NOWY):
   - Przed implementacją agent przedstawia plan (pliki, kroki, uzasadnienie, powiązanie z wymaganiami) do zatwierdzenia przez użytkownika.
5. Implementation loop:
   - Domain Implementer
   - Code Reviewer
   - Opcjonalny project-specific preflight gate z `.github/agents/workflow-preflight.ps1` dla dotknietych plikow
   - Test Finisher stack-aware, bez cross-stack provisioning
6. Final validate + report
7. Iteration Summary (NOWY):
   - Po implementacji agent automatycznie generuje podsumowanie: co zostało zrobione, dlaczego, powiązanie z plikami i wymaganiami.
   - Podsumowanie iteracji jest ingestowane do grafu RAG jako decision/summary (przez `.github/agents/rag/rag-ingest-decision.ps1`).
   - Jeśli dodano testy Gherkin, automatycznie ingestuje je do grafu RAG jako wiedzę domenową (feature_summary, powiązanie z plikami i capability).
   - Po ingest podsumowania i testów automatycznie uruchamiana jest walidacja RAG (`validate-rag-graph.ps1`).
   - W przypadku regresji/FAIL uruchamiana jest automatyczna analiza przyczyny (wtf) i raportowana w logu workflow.

## Preflight Gate (nowe)

Przed uruchomieniem testow wykonujemy twardy preflight dla dotknietych plikow:

`powershell -ExecutionPolicy Bypass -File .github/agents/workflow-preflight.ps1 -Paths <lista-dotknietych-plikow>`

Preflight pozostaje obowiazkowy, ale po jego przejsciu uruchamiamy tylko walidacje i checki dla stosu dotknietego zmiana.

Skrypt sprawdza:

- duplikaty definicji krokow Cucumber (`Given/When/Then`) w `src/**/tests/steps/*`
- stan testu poza Cucumber `World` / Reqnroll `ScenarioContext` (np. modulowe `const world = {}`) w step definitions
- zbyt ogolne frazy krokow BDD (np. `When I save the form`, `Then it should work`)
- naruszenia stylu (`sx=` i `styled.<html-tag>`) dla przekazanych plikow frontend
- fallback stringi i18n w `t('key', 'fallback')` dla przekazanych plikow frontend
- rozmiar plikow (limit >200 fizycznych linii) dla przekazanych plikow; to celowy guard pod koszt kontekstu dla slabszych modeli
- test target guard (obecnosc `.feature` w domenie)

Przy wyniku FAIL zatrzymujemy finalize do czasu poprawy (`blocked`).

Dodatkowo przed finalize uruchamiany jest gate mocowania skryptow:

`powershell -ExecutionPolicy Bypass -File .github/agents/validate-script-anchoring.ps1 -ProjectRoot . -EmitJson`

Kryterium PASS:

- kazdy `*.ps1` z `.github/agents/**` ma przypisany `pipeline_stage` i przynajmniej jeden skill,
- wszystkie wskazane skille istnieja fizycznie w `.github/skills/*`.

## Test Finisher (kontrakt stack-aware)

Test Finisher dopina testy i walidacje tylko dla aktywnego stosu:

- C#: preflight, targeted errors/build i Reqnroll dla dotknietej zmiany C#.
- React: preflight, targeted errors/build i Cucumber dla dotknietej zmiany React.
- Python: lekki env-readiness tylko dla Python; Test Finisher nie uruchamia automatycznego `pip install` ani reprovisioningu w petli walidacji, a przy brakach srodowiska klasyfikuje problem jako `env/setup`, ustawia status `blocked` i blokuje finalize; najpierw targeted `pytest` / `pytest-bdd`, pelny suite lub coverage tylko dla wspolnych helperow/core albo na wyrazne polecenie.

Test Finisher nie wykonuje cross-stack provisioning. Dla zmian C# i React nie uruchamia pythonowych checkow srodowiska, diagnostyki slow-run Python, `pip install` ani coverage gate dla domen Python.

## Polityka kontekstu

Pracujemy na krotkich iteracjach i ograniczonym scope (1 cel, 1-3 pliki na task) bez mechanizmu rollover.

## Workflow Metrics

Mierzymy efektywnosc przez:

- `WFI` (Workflow Friction Index) - metryka glowna, im nizej tym lepiej.
- `UCA` (User Correction & Clarification Load) - ile uzytkownik musi doprecyzowac i korygowac zachowanie.
- `FPY` (First Pass Yield) - ile taskow domykamy bez reopen.
- `VPR` (Validation Pass Rate) - skutecznosc walidacji build/test.
- `PTI` (Premium Tokens per Iteration) - sredni koszt tokenow premium na iteracje.
- `PTB` (Premium Token Budget Usage) - procent wykorzystania miesiecznego budzetu premium.
- `MTCR` (Monthly Task Capacity Remaining) - ile iteracji realnie zostalo w tym miesiacu.

Log iteracji prowadzimy w:

- .github/agents/workflow-metrics-log.csv

Automatyczne dopisanie rekordu po finalize:

- .github/agents/log-workflow-metrics.ps1

Skrypt metryk po dopisaniu rekordu domyslnie odswieza graf RAG (`RefreshRag=true`),
zeby baza wiedzy rosla razem z iteracjami workflow.

Wymuszenie: finalize iteracji bez odswiezenia RAG jest blokowane (`RefreshRag=false` => FAIL).

Nowe wymuszenia finalize (twarde gate):

- `EnforceRagKnowledgeCoverage=true` (domyslnie): blokada, gdy finalizacja nie obejmuje zadnej kategorii wiedzy RAG (`code` / `decision` / `chat` / `stats`).
- `EnforceRagWorkflowPhaseCoverage=true` (domyslnie): blokada, gdy telemetry query nie ma kompletu faz RAG dla dnia iteracji (`analysis`, `implementation`, `review`).

Logowanie jest domyslnie wykonywane automatycznie przez Test Finisher (bez recznej ingerencji uzytkownika).

Definicje i progi sa opisane w:

- .github/agents/workflow-metrics.md

## RAG Graph

Glowne skrypty:

- `.github/agents/build-rag-graph.ps1` - buduje graf (nodes/edges/token index).
- `.github/agents/query-rag-graph.ps1` - odpytuje graf po tokenach, domenie i typ wezla (scoring + freshness).
- `.github/agents/rag/rag-ingest-decision.ps1` - zapisuje artefakt decyzji i opcjonalnie odswieza graf.
- `.github/agents/validate-rag-graph.ps1` - waliduje aktualnosc wpisow RAG po hash plikow.
- `.github/agents/build-rag-context-pack.ps1` - buduje kompaktowy context pack dla zmienionych plikow.
- `.github/agents/log-workflow-chat-turn.ps1` - zapisuje szczegolowe turny rozmowy do `workflow-chat-log.jsonl` (granularny chat ingest).
- `.github/agents/rag/rag-ingest-feature.ps1` - ingestuje testy Gherkin (`.feature`) do grafu jako wiedzę domenową (feature_summary, powiązanie z plikami i capability).

Warstwa semantyczna (glebsze rozumienie):

- automatyczne `file_summary` dla plikow kodu (symbole + odpowiedzialnosc),
- automatyczne `feature_summary` dla feature BDD (scenariusze + intencja),
- automatyczny ingest testów Gherkin do grafu przy każdej iteracji,
- mapowanie decision/feature/file na `business_capability`,
- relacje zaleznosci kodu (`depends_on_file`, `depends_on_external`),
- relacje feature -> step definitions (`implemented_by_step`).

Scoring query (zeby skracac rozumowanie agenta):

- punktacja oparta o trafienia tokenow, typ wezla i stopien polaczen,
- bonus za wpisy `fresh`,
- kara lub filtr dla wpisow `stale` (domyslnie stale sa odrzucane: `ExcludeStale=true`).

Routing query (intent/phase-aware):

- status/review: preferowany tryb deterministic + mniejszy context budget,
- architecture/debug: preferowany tryb retrieval + priorytet dla decision/incident/change_set,
- output zawiera kontrakt odpowiedzi (`answer_contract`): `intents`, `referenced_node_ids`, `blockers`, `next_step`.

Validator aktualnosci:

- porownuje `metadata.hash` / `metadata.source_hash` wezla z aktualnym SHA256 pliku,
- zwraca liste `stale_nodes` i rekomendacje rebuildu grafu.

To pozwala agentowi odpowiadac na pytania o funkcje biznesowe i skutki zmian bez pelnego, recznego przegladania kazdego pliku.

## Query Telemetry (workflow phase)

Telemetry query RAG (`.github/agents/query-telemetry.csv`) zawiera teraz kolumne:

- `workflow_phase` (`analysis` | `implementation` | `review` | `other`)

Skrypt query ma parametr:

- `-WorkflowPhase` (domyslnie `analysis`)

Przyklad:

`powershell -ExecutionPolicy Bypass -File .github/agents/query-rag-graph.ps1 -ProjectRoot . -Query "split backend service" -WorkflowPhase implementation -Limit 10`

Raport telemetry (`report-rag-query-telemetry.ps1`) zwraca przekroj:

- `by_workflow_phase` (q, avg usefulness, avg latency)

## Chat Ingest (granularny)

Poza agregatem (`workflow-summary-log.csv`) ingestujemy tez pelny przebieg rozmowy:

- plik: `.github/agents/workflow-chat-log.jsonl`
- node type: `conversation_turn`
- relacja: `conversation` -> `has_turn` -> `conversation_turn`

Przyklad dopisania turnu:

`powershell -ExecutionPolicy Bypass -File .github/agents/log-workflow-chat-turn.ps1 -IterationId it-123 -Domain wizard -Role assistant -Message "zrobiono split hooka"`

Przy finalizacji iteracji odswiezenie incremental obejmuje automatycznie:

- kod,
- decyzje,
- chat (`workflow-summary-log.csv` + `workflow-chat-log.jsonl`),
- statystyki.

Przyklad budowy:

`powershell -ExecutionPolicy Bypass -File .github/agents/build-rag-graph.ps1 -ProjectRoot . -OutputDir .github/agents/rag`

Przyklad selektywnej regeneracji (bez utraty reszty grafu):

`powershell -ExecutionPolicy Bypass -File .github/agents/build-rag-graph.ps1 -ProjectRoot . -OutputDir .github/agents/rag -PartialRebuildScope index`

`powershell -ExecutionPolicy Bypass -File .github/agents/build-rag-graph.ps1 -ProjectRoot . -OutputDir .github/agents/rag -PartialRebuildScope summaries`

`powershell -ExecutionPolicy Bypass -File .github/agents/build-rag-graph.ps1 -ProjectRoot . -OutputDir .github/agents/rag -PartialRebuildScope index-and-summaries`

Wygodny wrapper:

`powershell -ExecutionPolicy Bypass -File .github/agents/refresh-rag-sections.ps1 -ProjectRoot . -Scope index`

`powershell -ExecutionPolicy Bypass -File .github/agents/refresh-rag-sections.ps1 -ProjectRoot . -Scope summaries`

`powershell -ExecutionPolicy Bypass -File .github/agents/refresh-rag-sections.ps1 -ProjectRoot . -Scope index-and-summaries`

Przyklad query:

`powershell -ExecutionPolicy Bypass -File .github/agents/query-rag-graph.ps1 -ProjectRoot . -RagDir .github/agents/rag -Query "workflow optimizer" -Limit 10`

Przyklad walidacji hash:

`powershell -ExecutionPolicy Bypass -File .github/agents/validate-rag-graph.ps1 -ProjectRoot . -RagDir .github/agents/rag -EmitJson`

Przyklad fail-fast guard (blokuje regresje metryk):

`powershell -ExecutionPolicy Bypass -File .github/agents/guard-rag-graph.ps1 -ProjectRoot . -RagDir .github/agents/rag -Mode full`

Aktualizacja baseline (wykonac tylko po celowej, zaakceptowanej poprawie jakosci):

`powershell -ExecutionPolicy Bypass -File .github/agents/guard-rag-graph.ps1 -ProjectRoot . -RagDir .github/agents/rag -Mode full -UpdateBaseline`

Przyklad context-pack (duzy boost oszczedzania tokenow na start iteracji):

`powershell -ExecutionPolicy Bypass -File .github/agents/build-rag-context-pack.ps1 -ProjectRoot . -RagDir .github/agents/rag -MaxItems 20 -EmitJson`

Sugerowany start iteracji (minimalny koszt tokenow):

1. `build-rag-graph.ps1` (odswiezenie grafu)
2. `validate-rag-graph.ps1` (sprawdzenie stale wpisow po hash)
3. `build-rag-context-pack.ps1` (wstrzykniecie tylko potrzebnego kontekstu do kolejnego promptu)

Przyklad ingest decyzji:

`powershell -ExecutionPolicy Bypass -File .github/agents/rag/rag-ingest-decision.ps1 -ProjectRoot . -Id split-wizard-panel -Title "Split wizard panel" -Domain wizard -Summary "Rozbicie duzego komponentu"`

## Zasady

- Optimized by default
- Brak zbednych etapow
- Taski male i testowalne
- Nigdy nie commituj automatycznie

## Q&A State Contract

Pytania uzytkownika nie przelaczaja agenta poza workflow.

Po kazdej odpowiedzi Q&A (gdy task jest aktywny) wymagany jest checkpoint:

- `WORKFLOW_STAGE`
- `STATE` (`in_progress` lub `blocked`)
- `NEXT_STEP`
