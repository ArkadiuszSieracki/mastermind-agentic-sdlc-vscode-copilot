# Documentation Policy (Workflow)

Ten dokument ustala minimalny standard dokumentacji dla kazdej iteracji zmian.

## Cel

Dokumentacja nie moze "uciekac" z procesu implementacji. Zmiana bez aktualizacji dokumentacji jest niekompletna.

## Minimalny DoD dokumentacji

Kazda iteracja zmieniajaca workflow, RAG lub gate musi zawierac:

1. Aktualizacje `.github/agents/README.md` (sekcja operacyjna + uzycie).
2. Aktualizacje testow, jesli zmienia sie kontrakt skryptu.
3. Krotki wpis "co sie zmienilo" w opisie iteracji (summary lub raport).

## Kiedy aktualizowac README

README aktualizujemy obowiazkowo gdy zmiana dotyczy jednego z ponizszych:

- nowe parametry skryptow (`param(...)`),
- nowe pola telemetry/CSV,
- nowe gate'y lub zmiana domyslnego zachowania gate,
- nowe pliki logow, nowe typy nodow lub relacji grafu RAG,
- nowe kroki uruchomieniowe dla workflow.

## Kiedy aktualizowac testy

Testy aktualizujemy obowiazkowo gdy zmiana dotyczy:

- schematu CSV,
- formatu outputu JSON,
- warunkow przejscia/fail gate,
- nowego source ingestu do grafu.

## Checklist przed finalize

1. Czy README opisuje nowe parametry i zachowanie?
2. Czy testy odzwierciedlaja nowy kontrakt?
3. Czy finalizacja aktualizuje baze wiedzy: code/decision/chat/stats?
4. Czy telemetry obejmuje fazy `analysis`, `implementation`, `review`?

Brak spelnienia checklisty = iteracja wraca do poprawy.
