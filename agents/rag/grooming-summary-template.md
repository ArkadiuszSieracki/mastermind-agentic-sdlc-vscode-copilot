# RAG Grooming Summary Template

---
**Data groomingu:** [DATA]
**Specjaliści:** [Imię Nazwisko, rola]
**Zakres:** [obszar/domena]

## Wnioski z groomingu
- [Wniosek 1]
- [Wniosek 2]
- ...

## Plan akcji
1. [Krok 1]
2. [Krok 2]
3. ...

## Podsumowanie końcowe
- [Podsumowanie, decyzje, status GO/NO-GO]

---

**Instrukcja:**
- Po każdym groomingu agent automatycznie generuje i commit'uje dokument podsumowujący do `.github/agents/rag/grooming-summary-YYYYMMDD-HHMM.md`.
- Plik zawiera: datę, listę specjalistów, zakres, wnioski, plan akcji i podsumowanie końcowe.
- Plik jest automatycznie dołączany do artefaktów RAG i linkowany w logu workflow.
