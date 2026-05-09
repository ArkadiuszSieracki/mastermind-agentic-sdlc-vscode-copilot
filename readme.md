## Running Tests

The test harness (`tests/test_harness.py`) provides deterministic verification of the 7-step pipeline without requiring external LLM services. All tests use stubs (StubLLM, StubRAG, StubBehaviorist) for complete reproducibility.

### Quick Start

```bash
# Run all tests
pytest tests/test_harness.py

# Run with coverage report (terminal + XML)
pytest --cov=mastermind_mcp.server --cov=mastermind_mcp.rag --cov=mastermind_mcp.behaviorist --cov-report=term-missing --cov-report=xml tests/test_harness.py

# Run specific test (using pytest -k)
pytest -k sampling_error tests/test_harness.py
pytest -k "parse_error or validation_error" tests/test_harness.py
pytest -k "not whitelist" tests/test_harness.py

# Verbose output
pytest -v tests/test_harness.py

# Generate HTML coverage report
pytest --cov=mastermind_mcp.server --cov=mastermind_mcp.rag --cov=mastermind_mcp.behaviorist --cov-report=html tests/test_harness.py
# Opens htmlcov/index.html
```

### Using run_tests.py Helper

```bash
# Run all tests
python run_tests.py

# Run selective test
python run_tests.py -k sampling_error

# Generate coverage
python run_tests.py --coverage

# Generate HTML coverage
python run_tests.py --html

# Ingest coverage into RAG + generate report
python run_tests.py --rag-ingest

# Combined: verbose + coverage
python run_tests.py -v --coverage
```

### Coverage Configuration

Coverage is configured in `.coveragerc` to instrument three core files:

- `server.py`: MCP skills, error handling, retry policy
- `rag.py`: Chunking, retrieval, context formatting
- `behaviorist.py`: Snapshot API, whitelist enforcement, observe events

Excluded from coverage:

- `tests/*` (test infrastructure)
- `stub_*` (test mocks)
- `__init__.py` (module initialization)

### Test Infrastructure

**Available Tests (8 deterministic cases):**

1. `test_sampling_error` - Verifies sampling failure handling (retry_count=0, event_type logged)
2. `test_parse_error_then_success` - Tests JSON parse recovery with retry (retry_count ≤ 1)
3. `test_validation_error` - Validates schema validation error (retry_count=0)
4. `test_snapshot_chunking_passed_to_rag_and_sampling` - Ensures Behaviorist chunking config applied to RAG
5. `test_preflight_whitelist` - Confirms preflight rule whitelist enforcement
6. `test_replay_returns_identical_output` - Verifies replay(trace_id) returns identical final structured JSON
7. `test_replay_does_not_call_llm` - Verifies replay executes without sampling
8. `test_diff_detects_differences` - Verifies diff_traces detects output/prompt differences

## Deterministic Replay Engine

The MCP server now includes a deterministic replay engine driven by `trace_id`.

### Snapshot Storage

Each skill writes JSONL snapshots to:

```text
snapshots/<skill_name>/<trace_id>.jsonl
```

Each timeline entry records deterministic replay data, including:

- full skill input JSON
- system prompt after Behaviorist pre-skill snapshot
- user prompt after RAG retrieval
- RAG context after chunking (with serialized chunk metadata)
- Behaviorist override snapshot
- raw LLM response
- strict parse result
- recovery parse result
- Pydantic validation result
- final structured JSON
- Behaviorist event_type
- timestamp
- schema_version

### Replay API

Implemented in `src/mastermind_mcp/replay.py`:

```python
record_snapshot(trace_id, snapshot)
load_snapshot(trace_id)
replay_trace(trace_id)
diff_traces(trace_id_a, trace_id_b)
```

### MCP Tools

New MCP tools available in server:

```text
replay_trace(trace_id)
diff_traces(trace_id_a, trace_id_b)
```

- `replay_trace` returns final output, full timeline, and snapshot metadata.
- `diff_traces` returns deterministic comparison output:

```json
{
  "same": false,
  "differences": [{ "field": "system_prompt", "a": "...", "b": "..." }]
}
```

### Determinism Constraints

Replay is read-only and does not execute runtime pipeline stages:

- no LLM sampling
- no RAG query
- no Behaviorist pre_skill
- no Behaviorist.observe

Replay reconstructs output strictly from stored snapshots.

**Frozen Semantics (DO NOT MODIFY):**

Retry Policy:

- `sampling_error`: retry = 0 (fail immediately)
- `parse_error`: retry ≤ 1 (one extra attempt on JSON parse failure only)
- `validation_error`: retry = 0 (fail immediately)

Behavioral Observation:

- `observe()` called on ALL event types: success, sampling_error, parse_error, validation_error
- event_type parameter is immutable
- Behaviorist snapshot (system_prompt + chunking) is per-call immutable

## Golden-File Regression Testing

Golden files are replay-based regression oracles storing only the final structured output.

### Golden Directory Layout

Golden outputs are stored in:

```text
golden/
   <skill_name>/
      <case_name>.json
```

Each golden file contains only final structured JSON output. Timeline data remains in snapshots and replay traces.

### Generate Golden Files

Use MCP tool:

```text
generate_golden(skill_name, input_json, case_name)
```

Flow:

1. Executes selected skill normally.
2. Captures trace_id.
3. Runs replay for that trace.
4. Saves replay final_output into golden file.

Response shape:

```json
{
  "trace_id": "...",
  "golden_file": "golden/<skill>/<case>.json"
}
```

### Check Golden Files

Use MCP tool:

```text
check_golden(skill_name, input_json, case_name)
```

Flow:

1. Executes selected skill.
2. Runs replay for produced trace.
3. Loads golden file.
4. Compares final_output 1:1.

Response shape:

```json
{
  "match": true,
  "differences": []
}
```

If differences is not empty, regression is detected.

### Run Regression Suite

Run helper script:

```bash
python run_regression.py
```

Optional filter:

```bash
python run_regression.py --skill diagnose
```

Example report:

```text
[OK] diagnose/login_failure
[FAIL] plan/add_training_button
   - differences: [...]
```

### Interpreting Diff

Each diff entry contains:

- path: JSON path of mismatch
- expected: value from golden
- actual: value from replay final_output

Non-empty diff means behavior changed relative to baseline.

### Updating Golden Files Safely

Update golden files only when behavior change is intentional:

1. Validate change reason (feature, bugfix, spec update).
2. Regenerate affected cases with generate_golden.
3. Re-run full regression suite.
4. Review diffs before commit.

### Replay-Assisted Debugging

When a regression appears:

1. Run check_golden to confirm mismatch.
2. Inspect replay_trace(trace_id) to reconstruct deterministic path.
3. Use diff_traces(old_trace, new_trace) to isolate changed prompt/context/output fields.
4. Fix issue and re-run regression suite.

### Dependencies

Test harness requires:

```bash
pip install pytest pytest-cov
```

Or install optional test dependencies:

```bash
pip install -e ".[test]"
```

Zbuduj MCP‑serwer o nazwie mastermind-mcp, który implementuje agentowy pipeline naprawy i rozwoju kodu w 7 krokach.
Serwer ma wystawiać skille, które realizują każdy krok jako osobną, atomową funkcję.
Każdy skill musi mieć minimalny kontekst wejściowy i zwracać strukturalny JSON.

1. Wymagane skille MCP
   Zaimplementuj następujące skille:

diagnose(problem_description, logs, code_chunks) → Diagnosis
Wykonuje pełną diagnozę w jednej odpowiedzi, zawierającą 4 sekcje:

Reprodukcja problemu

Lokalizacja błędu

Analiza przyczyny

Propozycja 2–3 wariantów naprawy

Zwróć JSON:

Kod
{
"reproduction": "...",
"location": "...",
"analysis": "...",
"variants": [
{"name": "A", "description": "..."},
{"name": "B", "description": "..."}
],
"touched_files": ["..."]
}
classify(diagnosis) → ActionType
Na podstawie diagnozy zwróć typ akcji:

UI_FIX

DOMAIN_FIX

WORKFLOW_FIX

EVENT_HANDLER_FIX

STATE_MACHINE_FIX

FEATURE_ADD

BUGFIX

Zwróć JSON:

Kod
{"action_type": "UI_FIX"}
preflight(action_type, touched_files) → Rules
Zaimplementuj deterministyczny preflight (C# logic), który zwraca reguły techniczne:

max_lines_per_file

required_tests

forbidden_patterns

naming_rules

boundaries

xml_docs_required

changelog_required

Zwróć JSON:

Kod
{
"rules": {
"max_lines_per_file": 200,
"required_tests": ["unit", "integration"],
"forbidden_patterns": ["DateTime.Now", "static state"],
"naming_rules": ["PascalCase for classes"],
"boundaries": ["UI cannot call Domain directly"],
"xml_docs_required": true,
"changelog_required": true
}
}
plan(diagnosis, rules) → Plan
Na podstawie diagnozy i reguł wygeneruj plan implementacji:

atomiczne kroki

każdy krok ma nazwę, opis, dotknięte pliki

Zwróć JSON:

Kod
{
"steps": [
{"id": 1, "title": "Fix activation logic", "files": ["..."]},
{"id": 2, "title": "Add spinner", "files": ["..."]}
]
}
implement_step(step, code_chunks, rules) → Patch
Zaimplementuj pojedynczy krok planu.

Zwróć JSON:

Kod
{
"patch": "diff patch here",
"explanation": "..."
}
review(patch, rules) → ReviewResult
Sprawdź patch względem reguł preflightu.

Zwróć JSON:

Kod
{
"approved": true,
"issues": []
}
lub

Kod
{
"approved": false,
"issues": ["file exceeds 200 lines", "missing XML docs"]
}
finalize(patch, documentation) → FinalOutput
Zwróć finalny PR‑ready output:

Kod
{
"final_patch": "...",
"changelog": "...",
"documentation_updates": "..."
} 2. Wymagania architektoniczne
Każdy skill musi być atomowy i mieć minimalny kontekst.

Żaden skill nie może wykonywać pracy innego skilla.

Serwer musi być deterministyczny i przewidywalny.

Każdy skill musi zwracać strukturalny JSON.

Serwer musi być gotowy do integracji z agentem‑koordynatorem.

Serwer musi być zgodny z MCP (Model Context Protocol).

3. Wymagania dotyczące AI Behaviorism
   Dodaj meta‑warstwę:

logowanie zachowań skilli,

wykrywanie wzorców błędów,

możliwość modyfikacji promptów skilli,

możliwość modyfikacji chunkingu kodu,

możliwość modyfikacji reguł preflightu.

Zaimplementuj to jako:

Kod
behaviorist.analyze(skill_name, input, output) → BehaviorReport 4. Wygeneruj:
pełny kod MCP‑serwera,

definicje skilli,

schemat JSON dla każdego skilla,

strukturę katalogów,

minimalny przykład użycia.
