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

## Timeline Visualizer (Snapshot-Based)

Timeline Visualizer is an observational layer built on top of replay snapshots.
It does not modify runtime semantics (retry policy, Behaviorist.observe, or chunking).

### Module Layout

```text
mastermind-mcp/visualizer/
   __init__.py
   timeline.py
   diff_view.py
   html_renderer.py
   view.py
   diff.py
   static/
      style.css
      script.js
```

### View One Trace Timeline

From `mastermind-mcp` directory:

```bash
python -m visualizer.view <trace_id>
```

This command:

1. Loads snapshots from `snapshots/<skill>/<trace_id>.jsonl`.
2. Builds sorted timeline events.
3. Renders HTML timeline with collapsible stages and JSON details.
4. Saves output to `visualizer/output/<trace_id>.html`.
5. Opens the file in browser.

### Compare Two Traces

```bash
python -m visualizer.diff <trace_id_a> <trace_id_b>
```

This command:

1. Loads both timelines from snapshot files.
2. Compares replay-relevant fields:
   - system prompt
   - user prompt
   - RAG context
   - Behaviorist overrides
   - raw LLM response
   - parsed JSON
   - final output
3. Renders side-by-side HTML diff.
4. Saves output to `visualizer/output/diff-<trace_id_a>-<trace_id_b>.html`.
5. Opens the file in browser.

### Debugging Regressions with Visualizer

Recommended workflow:

1. Detect mismatch with `check_golden` or `run_regression.py`.
2. Open both timelines with visualizer (`view` or `diff`).
3. Locate first stage where behavior diverges.
4. Confirm with `diff_traces(trace_id_a, trace_id_b)`.
5. Fix and re-run golden regression checks.

## Visualizer 2.0 + 2.1 (React + FastAPI)

Visualizer 2.0/2.1 is a **read-only** observability layer for timeline, diff, golden regression, and behavior heatmap analysis.
It reads only existing snapshot/replay/golden artifacts and **never** alters runtime policy, `Behaviorist.observe` semantics, or chunking behavior.

### Project Structure

```text
visualizer-api/
   main.py                  # FastAPI app, router wiring (base + /api prefix)
   requirements.txt
   api/
      timeline.py           # GET /api/timeline/{trace_id}
      diff.py               # GET /api/diff/{trace_id_a}/{trace_id_b}
      golden.py             # GET /api/golden   (2.0 Golden integration)
      behavior.py           # GET /api/behavior/{trace_id}  (2.1 Heatmap)
   models/
      timeline.py
      diff.py

visualizer-ui/
   package.json
   vite.config.js           # proxy /api → http://localhost:8001
   src/
      api/
         timeline.js        # fetchTimeline(traceId)
         diff.js            # fetchDiff(a, b)
         golden.js          # fetchGolden()
         behavior.js        # fetchBehavior(traceId)
      components/
         TimelineView.jsx   # sorted event list, click-to-select, external jump
         EventDetails.jsx
         DiffView.jsx
         Heatmap.jsx        # stage × event_type matrix (2.1)
         RetryChart.jsx
         ChunkingChart.jsx
      pages/
         TimelinePage.jsx   # /timeline/:trace_id  — includes heatmap panel
         DiffPage.jsx       # /diff/:a/:b
         GoldenCasesPage.jsx  # /golden  (2.0 integration)
      styles/
         timeline.css
         diff.css
      App.jsx
      main.jsx
```

---

### Prerequisites

| Tool    | Version |
| ------- | ------- |
| Python  | ≥ 3.10  |
| Node.js | ≥ 18    |
| npm     | ≥ 9     |

---

### 1. Start the Backend (FastAPI)

```bash
cd visualizer-api
pip install -r requirements.txt
uvicorn main:app --reload --port 8001
```

Confirm it's running:

```bash
curl http://localhost:8001/api/cases
# → [{"skill": "diagnose", "trace_id": "abc123", ...}, ...]
```

**All backend endpoints:**

| Method | URL                                   | Description                               |
| ------ | ------------------------------------- | ----------------------------------------- |
| `GET`  | `/api/cases`                          | List all available trace cases            |
| `GET`  | `/api/timeline/{trace_id}`            | Full event timeline for one trace         |
| `GET`  | `/api/diff/{trace_id_a}/{trace_id_b}` | Field-level diff between two traces       |
| `GET`  | `/api/golden`                         | All golden regression cases with metadata |
| `GET`  | `/api/behavior/{trace_id}`            | Behavior observe events for heatmap       |

---

### 2. Start the Frontend (React + Vite)

```bash
cd visualizer-ui
npm install
npm run dev
```

The dev server starts at **http://localhost:5173**. All `/api/*` requests are proxied to `http://localhost:8001`.

---

### 3. Run Tests

#### Backend API tests (pytest)

```bash
cd mastermind-mcp
.\.venv\Scripts\python -m pytest tests/test_visualizer_api.py -v
```

Expected output:

```
PASSED tests/test_visualizer_api.py::test_fastapi_timeline_endpoint_returns_events
PASSED tests/test_visualizer_api.py::test_fastapi_diff_endpoint_returns_differences
PASSED tests/test_visualizer_api.py::test_fastapi_golden_endpoint_returns_case_rows
PASSED tests/test_visualizer_api.py::test_fastapi_behavior_endpoint_returns_event_types
4 passed
```

#### Frontend UI tests (vitest)

```bash
cd visualizer-ui
npm run test
```

Expected output:

```
✓ src/components/TimelineView.test.jsx
✓ src/pages/GoldenCasesPage.test.jsx
✓ src/components/Heatmap.test.jsx
3 passed
```

---

### 4. Using the UI

#### Timeline View — `/timeline/:trace_id`

Shows all pipeline events for one trace in chronological order.

**Example URL:**

```
http://localhost:5173/timeline/abc123
```

**What you see:**

- List of events sorted by timestamp (pre_skill, rag_retrieval, sampling, parse, validate, observe, etc.)
- Click any event → `EventDetails` panel opens on the right with full JSON payload
- **Heatmap panel** (Visualizer 2.1) appears below the timeline:
  - Axes: stage (rows) × event_type (columns)
  - Cell color intensity = number of occurrences (white → deep red)
  - Hover over a cell → tooltip shows `stage / event_type / count`
  - Click a cell → jumps to the corresponding event in the timeline list above

**Example — navigate directly to a trace from CLI:**

```bash
# Get all traces from backend
curl http://localhost:8001/api/cases | python -m json.tool
# Copy a trace_id, e.g. "abc123", then open:
# http://localhost:5173/timeline/abc123
```

---

#### Diff View — `/diff/:trace_id_a/:trace_id_b`

Side-by-side comparison of two traces.

**Example URL:**

```
http://localhost:5173/diff/abc123/def456
```

**What you see:**

- Replay-relevant fields shown in two columns (A vs B)
- Changed fields highlighted
- Fields compared: `system_prompt`, `user_prompt`, `rag_context`, `behaviorist_overrides`, `raw_llm_response`, `parsed_json`, `final_output`

**Example — compare a known-good trace with a suspect one:**

```bash
curl http://localhost:8001/api/diff/abc123/def456 | python -m json.tool
# → {"same": false, "differences": [{"field": "system_prompt", "a": "...", "b": "..."}]}
```

---

#### Golden Cases View — `/golden`

Browse all golden regression cases in one table.

**URL:**

```
http://localhost:5173/golden
```

**What you see:**

| Skill    | Case          | Trace  | Timeline | Diff     |
| -------- | ------------- | ------ | -------- | -------- |
| diagnose | login_failure | abc123 | [View →] | [Diff →] |
| plan     | add_button    | def456 | [View →] | [Diff →] |

- **Timeline** link → opens `/timeline/:trace_id` for that golden trace
- **Diff** link → opens `/diff/:golden_trace/:latest_trace` (useful during regression debugging)

**Backend endpoint example:**

```bash
curl http://localhost:8001/api/golden | python -m json.tool
```

Expected shape:

```json
[
  {
    "skill": "diagnose",
    "case": "login_failure",
    "trace_id": "abc123",
    "input": {
      "problem_description": "...",
      "logs": "...",
      "code_chunks": "..."
    }
  },
  {
    "skill": "plan",
    "case": "add_button",
    "trace_id": "def456",
    "input": { "diagnosis": "...", "rules": {} }
  }
]
```

---

#### Behavior Heatmap — embedded in `/timeline/:trace_id`

The heatmap is automatically loaded on the `TimelinePage` when viewing any trace.

**Backend endpoint example:**

```bash
curl http://localhost:8001/api/behavior/abc123 | python -m json.tool
```

Expected shape:

```json
[
  {
    "stage": "pre_skill",
    "event_type": "success",
    "timestamp": "2026-05-09T10:00:01Z"
  },
  {
    "stage": "sampling",
    "event_type": "sampling_error",
    "timestamp": "2026-05-09T10:00:03Z"
  },
  {
    "stage": "sampling",
    "event_type": "parse_error",
    "timestamp": "2026-05-09T10:00:05Z"
  },
  {
    "stage": "validate",
    "event_type": "success",
    "timestamp": "2026-05-09T10:00:07Z"
  }
]
```

The heatmap aggregates these events into a **stage × event_type** intensity matrix and renders it inline on the timeline page.

---

### 5. Complete "Start Everything" Quickstart

Open two terminals:

**Terminal 1 — Backend:**

```bash
cd mastermind-mcp
.\.venv\Scripts\Activate.ps1          # Windows PowerShell
cd ..\visualizer-api
uvicorn main:app --reload --port 8001
```

**Terminal 2 — Frontend:**

```bash
cd visualizer-ui
npm run dev
```

Then open **http://localhost:5173** in a browser.

From the root `/` (Cases list), pick a trace and navigate to:

- `/timeline/:trace_id` — inspect pipeline events + behavior heatmap
- `/diff/:a/:b` — compare two traces
- `/golden` — browse all regression baselines

---

### 6. Regression Debug Workflow (end-to-end example)

```bash
# Step 1: Run golden regression suite
cd mastermind-mcp
python run_regression.py
# → [FAIL] diagnose/login_failure
#      differences: [{"field": "final_output.variants", ...}]

# Step 2: Get the failing trace_id from the run log, e.g. "new_trace_xyz"

# Step 3: Open the golden trace and the failing trace side by side
# http://localhost:5173/diff/abc123/new_trace_xyz

# Step 4: Heatmap will show if sampling_error rate increased
# http://localhost:5173/timeline/new_trace_xyz
# → click red heatmap cell "sampling × sampling_error"
# → jumps to the exact event in the timeline

# Step 5: Confirm diff via CLI
curl http://localhost:8001/api/diff/abc123/new_trace_xyz

# Step 6: Fix root cause, regenerate golden
python -c "from mastermind_mcp.golden import generate_golden; ..."
python run_regression.py
# → [OK] diagnose/login_failure
```

---

### Dependencies

Test harness requires:

```bash
pip install pytest pytest-cov
```

Or install optional test dependencies:

```bash
pip install -e ".[test]"
```

---

## Docker Setup (Visualizer 2.x + MCP Runtime)

Docker is **exclusively a launch layer**.
Runtime policy, `Behaviorist.observe`, retry policy, and chunking are defined entirely in source code and are not overridden by Docker configuration.

### Files

| File                        | Location          | Purpose                             |
| --------------------------- | ----------------- | ----------------------------------- |
| `Dockerfile.runtime`        | repo root         | MCP runtime                         |
| `Dockerfile.visualizer-api` | `visualizer-api/` | FastAPI read-only backend           |
| `Dockerfile.visualizer-ui`  | `visualizer-ui/`  | React/Vite multi-stage static build |
| `docker-compose.yml`        | repo root         | Orchestration + persistent volumes  |

### Persistent Volumes

Three named Docker volumes survive image rebuilds and `docker-compose down` (only removed with `docker-compose down -v`):

| Volume                     | Mount                  | Contains                     |
| -------------------------- | ---------------------- | ---------------------------- |
| `mastermind_mcp_graph`     | `/workspace/graph`     | Trace graph data             |
| `mastermind_mcp_snapshots` | `/workspace/snapshots` | JSONL replay snapshots       |
| `mastermind_mcp_golden`    | `/workspace/golden`    | Golden regression JSON files |

The visualizer-api mounts snapshots and golden as **read-only** (`:ro`), enforcing the observability-only constraint.

### Build & Start

```bash
# Build all three images
docker-compose build

# Start the full stack (detached)
docker-compose up -d

# Follow logs
docker-compose logs -f

# Stop (volumes preserved)
docker-compose down

# Stop AND remove volumes (destructive — wipes snapshots/golden/graph)
docker-compose down -v
```

After startup:

| Service        | URL                       |
| -------------- | ------------------------- |
| MCP Runtime    | http://localhost:8000     |
| Visualizer API | http://localhost:8001/api |
| Visualizer UI  | http://localhost:5173     |

### Rebuild a Single Service

```bash
# Rebuild only the UI (e.g. after React changes)
docker-compose build visualizer-ui
docker-compose up -d --no-deps visualizer-ui

# Rebuild only the API
docker-compose build visualizer-api
docker-compose up -d --no-deps visualizer-api
```

---

### Podman (alternative to Docker Compose)

If you prefer Podman, recent Podman releases include a `compose` command compatible with `docker-compose.yml`.

Prerequisite: Podman v4+ (or install `podman-compose` on older Podman).

Build and run with Podman Compose:

```bash
cd C:\Repos\mastermind-agentic-sdlc-vscode-copilot
podman compose build
podman compose up -d
```

Quick checks:

```bash
podman ps
podman compose ps
podman logs -f mastermind-visualizer-api
podman exec -it mastermind-mcp-runtime -- python -c "import mastermind_mcp.server; print('OK')"
```

Rebuild a single service with Podman Compose:

```bash
podman compose build visualizer-ui
podman compose up -d --no-deps visualizer-ui
```

Notes:

- If your Podman does not provide `podman compose`, install the standalone `podman-compose` (Python) or use the `podman-docker` compatibility layer and the `docker compose` CLI.
- On Windows, use Podman Desktop or run Podman inside WSL2; ports mapped by Podman Desktop are reachable on `localhost`.
- Named volumes are managed by Podman (`podman volume ls`, `podman volume inspect <name>`).

### Verify All Services Running

```bash
# Check health status
docker-compose ps

# Test MCP runtime import
docker-compose exec mcp-runtime python -c "import mastermind_mcp.server; print('OK')"

# Test API endpoint
curl http://localhost:8001/api/cases

# Test UI is serving
curl -I http://localhost:5173
```

### Environment Variables

| Variable       | Default                | Description               |
| -------------- | ---------------------- | ------------------------- |
| `SNAPSHOT_DIR` | `/workspace/snapshots` | Path to JSONL snapshots   |
| `GOLDEN_DIR`   | `/workspace/golden`    | Path to golden JSON files |
| `GRAPH_DIR`    | `/workspace/graph`     | Path to trace graph data  |

### Example: Run Regression Suite Inside Docker

```bash
# Run golden regression suite against the runtime container
docker-compose exec mcp-runtime python run_regression.py

# Optional: filter by skill
docker-compose exec mcp-runtime python run_regression.py --skill diagnose
```

### Example: Inspect a Snapshot From Inside the Container

```bash
# List snapshot files
docker-compose exec mcp-runtime ls /workspace/snapshots/

# Print a trace timeline (JSONL)
docker-compose exec mcp-runtime cat /workspace/snapshots/diagnose/abc123.jsonl | python -m json.tool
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
