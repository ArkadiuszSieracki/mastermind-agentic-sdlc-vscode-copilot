# Skill Playbook (Suggestion-Only)

Ten playbook jest **sugestia operacyjna**, a nie twarda polityka.

- Nie blokuje merge.
- Nie nadpisuje `.github/copilot-instructions.md`.
- Nie zastępuje decyzji inżynierskiej w konkretnym kontekście.

Cel: szybciej dobrać sensowny zestaw skilli do etapu pipeline i ograniczyć przypadkowe pominięcia.

## Jak czytać

- `recommended` = domyślny wybór, jeśli pasuje do zakresu.
- `optional` = użyj tylko gdy sygnały ryzyka są obecne.
- `skip` = świadomie pomiń, jeśli nie wnosi wartości.

## Scope Stage

- recommended: `workflow-task-simplification`, `workflow-context-guard`
- optional: `ddd-quality-check` (gdy zakres wielodomenowy), `workflow-security-gate` (gdy endpointy/auth), `split-exemption-identification` (gdy kandydat do splitu moze byc plikiem centralnym/registry), `workflow-optimizer` (gdy poprzednie iteracje mialy powtarzalne tarcie)
- skip: skille performance/testowe, jeśli brak sygnałów wydajności i zmian testowych

## Implement Stage

- recommended: `split-refactor-quality`, `component-purity` (frontend), `workflow-ui-ux-gate` (UI)
- optional: `react-performance` (duże listy/re-render), `db-optimization` i `ef-core-db-review` (backend DB), `split-exemption-identification` (walidacja decyzji keep-single)
- skip: `ui-test-patterns` podczas czystej implementacji, jeśli testy będą domykane w kolejnym kroku

## Review Stage

- recommended: `workflow-security-gate`, `workflow-refactor-docs`
- optional: `ddd-quality-check`, `react-performance`, `db-optimization`
- skip: skille niepowiązane z aktualnym ryzykiem zmiany

## Test Stage

- recommended: `ui-test-patterns`
- optional: `workflow-ui-ux-gate` (dla scenariuszy UI state), `component-purity` (gdy testy ujawniają wyciek logiki do komponentu)
- skip: heavy DB/performance skille bez zmian w tym obszarze

Kontrakt test stage:

- dla nowych step definitions zawsze sprawdzaj `World-only state` / `ScenarioContext-only state`,
- dla liczbowych argumentow preferuj `{int}` lub `{float}` zamiast `{string}`,
- nowe frazy krokow powinny zawierac kontekst domenowy/feature, jesli istnieje ryzyko konfliktu globalnego.

## Finalize Stage

- recommended: `workflow-metrics-telemetry`
- optional: `copilot-premium-usage-capture` (gdy potrzebny PRB/PTB z panelu), `workflow-refactor-docs`, `workflow-optimizer` (gdy trzeba zaplanowac korekty procesu na nastepna iteracje)
- skip: skille implementacyjne, jeśli kod i testy są już domknięte

Obowiazkowy gate finalize:

- uruchom `.github/agents/validate-script-anchoring.ps1 -ProjectRoot . -EmitJson`
- FAIL blokuje finalize, dopoki kazdy skrypt `*.ps1` nie ma przypisanego `pipeline_stage` i skilli
- mapowanie utrzymuj w `.github/agents/script-anchoring-rules.json`

## Szybkie heurystyki wyboru

1. Jeśli plik >150 fizycznych linii i rośnie: najpierw `split-refactor-quality`.
2. Jeśli plik jest glownie registry/slownikiem/codegen (np. `icons.ts`): uruchom `split-exemption-identification` przed decyzja o splicie.
3. Jeśli komponent zawiera logikę domenową: `component-purity`.
4. Jeśli lista ma 100+ rekordów: `react-performance`.
5. Jeśli zmieniasz endpoint/DB: `workflow-security-gate` + `ef-core-db-review` lub `db-optimization`.
6. Jeśli kończysz iterację: zawsze `workflow-metrics-telemetry`.
7. Jeśli dodajesz nowe kroki Cucumber/Reqnroll: użyj `ui-test-patterns` i trzymaj się kontraktu stepów przed pierwszym uruchomieniem pełnych testów.
8. Jeśli ten sam friction driver wraca 2+ razy: uruchom `workflow-optimizer` i wdroz jeden guard regresyjny w tej samej iteracji.

## Minimalny zestaw na iterację (domyślny)

- `workflow-task-simplification`
- `workflow-context-guard`
- `split-refactor-quality`
- `ui-test-patterns` (jeśli zmiana dotyka kodu aplikacyjnego)
- `workflow-metrics-telemetry`

## Dlugosc sesji i budzet kontekstu

- Przy dlugiej serii tur zatrzymuj kolejny duzy krok i potwierdz status bieżącej iteracji.
- Ograniczaj scope aktywnej iteracji do jednego celu i 1-3 plikow na task.
- Przed przejsciem do kolejnego etapu podsumuj fakty operacyjne: done, blockers, next step.

## Limit plikow a kontekst

- Limit `200` interpretujemy jako fizyczne linie pliku, nie logiczne linie kodu.
- Powod: mniejszy koszt kontekstu dla slabszych modeli i mniej szumu przy kolejnych iteracjach.
- Jesli plik dobija do `180-190` fizycznych linii, planuj split wczesniej zamiast docinac go na koncu.

## Antywzorce

1. "Odpal wszystko" bez sygnałów ryzyka.
2. Pomijanie testowego skilla mimo zmian w logice.
3. Traktowanie playbooka jako hard blocker.
4. Mierzenie sukcesu liczbą użytych skilli zamiast jakością wyniku.

## Definition of Good Use

- Wybrane skille są adekwatne do ryzyka.
- Nie ma nadmiarowych kroków.
- Decyzja o pominięciu skilla jest świadoma i krótko uzasadniona w raporcie.
