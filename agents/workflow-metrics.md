# Workflow Metrics (Agent Workflow)

Ten dokument definiuje metryki efektywnosci workflow i sposob ich interpretacji.

## 1) WFI - Workflow Friction Index (metryka glowna)

WFI pokazuje ile tarcia wystepuje na 1 domkniety task.
W raportach CSV zapisujemy WFI jako procent (np. `45.00%`).

Wzor:

WFI = (ReworkLoops + FailedValidations + BlockedTasks + UserClarificationTurns + BehaviorCorrectionEvents) / max(CompletedTasks, 1)

Uwaga operacyjna: workflow nie korzysta z rollover/handoff.

Skladowe:

- ReworkLoops: liczba petli poprawkowych po review/testach.
- FailedValidations: liczba nieudanych uruchomien build/test/lint.
- BlockedTasks: liczba taskow zatrzymanych przez brak danych lub blocker techniczny.
- UserClarificationTurns: liczba tur, w ktorych uzytkownik musial doprecyzowac wymagania, bo poprzedni krok agenta nie byl wystarczajaco trafny.
- BehaviorCorrectionEvents: liczba bezposrednich korekt stylu dzialania agenta (np. "nie to", "zrob inaczej", "wracamy", "bez kompatybilnosci").
- CompletedTasks: liczba taskow zakonczonych statusem completed.

Progi:

- WFI <= 0.30: bardzo dobrze
- 0.31-0.70: umiarkowane tarcie, monitorowac
- > 0.70: wymagane zmiany workflow

## 2) FPY - First Pass Yield

FPY = TasksCompletedWithoutReopen / max(CompletedTasks, 1)
W raportach CSV zapisujemy FPY jako procent (np. `82.50%`).

Cel: >= 0.70

## 3) VPR - Validation Pass Rate

VPR = PassedValidationRuns / max(AllValidationRuns, 1)
W raportach CSV zapisujemy VPR jako procent.

Cel: >= 0.80

## 4) UCA - User Correction & Clarification Load

UCA mierzy obciazenie uzytkownika w prowadzeniu agenta.

Wzor:

UCA = (UserClarificationTurns + BehaviorCorrectionEvents) / max(AllUserTurnsInIteration, 1)
W raportach CSV zapisujemy UCA jako procent.

Interpretacja:

- `UCA <= 0.20`: agent dobrze trafia intencje.
- `0.21-0.40`: umiarkowane straty komunikacyjne.
- `> 0.40`: wysoki koszt prowadzenia agenta, wymagane poprawki promptow i pipeline.

Cel: <= 0.25

## 5) PTU - Premium Token Utilization

PTU mierzy zuzycie tokenow premium na iteracje i ich wplyw na budzet miesieczny.

Jesli masz tylko procent z panelu Copilot (bez liczby calkowitej requestow), pracuj w trybie procentowym: przekaz `-PremiumUsagePercent`, a pola zalezne od nieznanego budzetu (`MonthlyPremiumTokenBudget`, `MTCR`) beda oznaczane jako `NA`.

Wzory:

PTI = PremiumTokensTotal / max(CompletedTasks, 1)

PTB = PremiumTokensMonthToDate / max(MonthlyPremiumTokenBudget, 1)

MTCR = floor((MonthlyPremiumTokenBudget - PremiumTokensMonthToDate) / max(AvgPremiumTokensPerIteration, 1))

Gdzie:

- PremiumTokensTotal: suma tokenow premium zuzytych w iteracji.
- PremiumTokensMonthToDate: suma tokenow premium od poczatku miesiaca.
- MonthlyPremiumTokenBudget: miesieczny limit premium tokenow.
- AvgPremiumTokensPerIteration: srednie zuzycie premium tokenow na iteracje z ostatnich 7 iteracji.
- MTCR: Monthly Task Capacity Remaining, estymowana liczba iteracji mozliwych do wykonania do konca miesiaca.

Uwagi praktyczne:

- Gdy znasz tylko procent, PTB nadal jest liczony i logowany (z `-PremiumUsagePercent`).
- Gdy nie znasz limitu miesiecznego i sredniego kosztu iteracji, MTCR jest `NA` (nie estymujemy na sile).

Progi:

- PTB <= 70%: zdrowy margines.
- 71%-90%: strefa ostrzegawcza.
- > 90%: oszczedzanie tokenow i zmiana strategii pracy.

Cel:

- PTI malejacy trend tydzien do tygodnia.
- MTCR dodatni i stabilny.

## 5.1) PRU - Premium Request Utilization

PRU mierzy zuzycie premium requests (nie tokenow), jesli panel dostawcy je raportuje.

Wzor:

PRB = PremiumRequestsUsed / max(MonthlyPremiumRequestsBudget, 1)

Uwagi praktyczne:

- Jesli masz tylko procent z panelu Copilot, przekaz `-PremiumRequestsUsagePercent`.
- Jesli brak danych o premium requests, zapisujemy `PRB=NA` (bez zgadywania).

## 5.2) PFR - Pre-flight Gate Pass Rate

PFR mierzy jak czesto pre-flight checklist przechodzi przed implementacja.

Wzor:

PFR = PreflightChecksPassed / max(PreflightChecksTotal, 1)

Cel: >= 0.80

Pre-flight checks (minimum):

- boundary scope (dotkniete domeny i pliki)
- i18n scope
- style guard (MUI/styled-components/theme)
- property drilling guard
- test target guard (BDD files)

Rekomendowane uruchomienie (dla dotknietych plikow):

`powershell -ExecutionPolicy Bypass -File .github/agents/workflow-preflight.ps1 -Paths <lista-dotknietych-plikow>`

Mapowanie do logowania metryk:

- `PreflightChecksTotal` = `total_checks`
- `PreflightChecksPassed` = `passed_checks`

## 5.3) SAR - Skill Adoption & Rejection

SAR mierzy wykorzystanie skilli i jak czesto wynik skilla zostaje odrzucony w petli quality.

Wzory:

SRR = SkillsRejectedTotal / max(SkillsUsedTotal, 1)

Pola logowane:

- `skills_used_total` - ile razy skill byl uzyty w iteracji
- `skills_rejected_total` - ile wynikow skilla odrzucono (review/test)
- `srr` - Skill Rejection Rate
- `skills_usage_map` - mapa czestosci per skill, format np. `component-purity:2|ui-test-patterns:1`
- `skills_rejected_map` - mapa odrzuconych wynikow per skill, format np. `component-purity:1`
- `skill_rejection_notes` - kiedy/na jakim etapie odrzucono wynik, np. `code-review:property-drilling`

Cel:

- SRR <= 0.20

## 7) Diagnoza i korekty

Jesli WFI jest wysokie, najpierw sprawdz najwieksza skladowa:

- Dominuje ReworkLoops: popraw scope i review gate przed implementacja.
- Dominuje FailedValidations: zmniejsz task size, uruchamiaj walidacje czesciej.
- Dominuje BlockedTasks: uszczelnij wymagania wejsciowe i Definition of Done.
- Dominuje UserClarificationTurns: popraw argument-hint i format output w agentach planowania/scope.
- Dominuje BehaviorCorrectionEvents: uprosc pipeline, usun etapy o niskiej wartosci i doprecyzuj reguly wykonania.
- PTB > 0.90 lub MTCR maleje gwaltownie: zmniejsz rozmiar taskow i ogranicz grooming do high-risk only.

## 8) Kadencja

- Loguj co iteracje (minimum jeden wpis na zakonczony loop).
- Rob cotygodniowy przeglad trendu WFI + UCA + FPY + VPR + PTI/MTCR + PRB + PFR + SRR.
- Zmiany workflow wdrazaj na podstawie 3 kolejnych iteracji, nie pojedynczego odchylenia.

## 9) Automatyzacja logowania (skrypt)

Po finalize uzyj:

`powershell -ExecutionPolicy Bypass -File .github/agents/log-workflow-metrics.ps1 -IterationId <id_iteracji> -Domain <domena> -CompletedTasks <n> -ReworkLoops <n> -FailedValidations <n> -BlockedTasks <n> -UserClarificationTurns <n> -BehaviorCorrectionEvents <n> -AllUserTurnsInIteration <n> -TasksCompletedWithoutReopen <n> -PassedValidationRuns <n> -AllValidationRuns <n> -PremiumTokensTotal <n> -PremiumTokensMonthToDate <n> -MonthlyPremiumTokenBudget <n> -AvgPremiumTokensPerIteration <n> -PremiumUsagePercent <0-100> -PremiumRequestsUsed <n> -MonthlyPremiumRequestsBudget <n> -PremiumRequestsUsagePercent <0-100> -PreflightChecksPassed <n> -PreflightChecksTotal <n> -SkillsUsedTotal <n> -SkillsRejectedTotal <n> -SkillsUsageMap <tekst> -SkillsRejectedMap <tekst> -SkillRejectionNotes <tekst> -MainFrictionDriver <tekst> -NextImprovement <tekst>`

Skrypt:

- liczy automatycznie WFI, UCA, FPY, VPR, PTI, PTB, MTCR, PRB, PFR, SRR,
- dopisuje gotowy wiersz do `.github/agents/workflow-metrics-log.csv`,
- dopisuje krotki raport do `.github/agents/workflow-summary-log.csv`.

Krotki raport (`short_report`) jest tworzony automatycznie i zawiera skondensowany stan iteracji:

- WFI, VPR, FPY, PFR, SRR,
- glowny driver tarcia,
- nastepna poprawke procesu.

Przyklad dla trybu "mam tylko procent z Copilot":

`powershell -ExecutionPolicy Bypass -File .github/agents/log-workflow-metrics.ps1 -IterationId pro-percent-only -PremiumUsagePercent 37.5 -CompletedTasks 2 -MainFrictionDriver unknown-budget -NextImprovement keep-tracking-pti`

Do szybkiego sprawdzenia bez zapisu:

`powershell -ExecutionPolicy Bypass -File .github/agents/log-workflow-metrics.ps1 -IterationId smoke-test -DryRun`

Do szybkiego sprawdzenia preflight bez failowania procesu (np. research):

`powershell -ExecutionPolicy Bypass -File .github/agents/workflow-preflight.ps1 -Paths <lista-dotknietych-plikow> -NoFailOnIssues`

Tryb `-DryRun` wypisuje teraz oba rekordy CSV: pelny metryk i krotki raport.

Jesli masz PowerShell 7, mozesz uzyc skrotu `pwsh` zamiast `powershell`.
