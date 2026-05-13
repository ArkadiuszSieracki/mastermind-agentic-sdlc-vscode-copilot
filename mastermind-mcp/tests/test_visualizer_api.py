from __future__ import annotations

import asyncio
import importlib
import json
import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from mastermind_mcp import replay, server
from tests.stub_behaviorist import StubBehaviorist
from tests.stub_llm import StubLLM
from tests.stub_rag import StubRAG


@pytest.fixture
def visualizer_api_app(monkeypatch: pytest.MonkeyPatch, tmp_path: Path):
    log_file = tmp_path / "behavior.log"
    overrides_file = tmp_path / "overrides.json"
    overrides_file.write_text("{}", encoding="utf-8")

    monkeypatch.setattr(server, "_rag", StubRAG())
    monkeypatch.setattr(server, "_behaviorist", StubBehaviorist(log_file, overrides_file))
    monkeypatch.setattr(replay, "_SNAPSHOTS_ROOT", tmp_path / "snapshots")

    api_root = Path(__file__).resolve().parents[2] / "visualizer-api"
    if str(api_root) not in sys.path:
        sys.path.insert(0, str(api_root))

    main = importlib.import_module("main")
    return main.app


def _run(coro):
    return asyncio.run(coro)


def _create_trace(trace_id: str) -> None:
    payload = json.dumps(
        {
            "reproduction": "r",
            "location": "core.py:1",
            "analysis": "a",
            "variants": [{"name": "A", "description": "d"}],
            "touched_files": ["core.py"],
        }
    )
    _run(
        server.diagnose_code(
            ctx=StubLLM([payload]),
            problem_description="api test",
            logs="none",
            code_chunks=[],
            trace_id=trace_id,
            schema_version="2.0",
        )
    )


def _create_trace_matching_diagnose_golden(trace_id: str) -> None:
    payload = json.dumps(
        {
            "reproduction": "User cannot login on first attempt with correct credentials",
            "location": "auth/login.py:42",
            "analysis": "Missing null check before credential validation causes exception on edge case",
            "variants": [
                {"name": "A", "description": "Add null guard before validation"},
                {"name": "B", "description": "Validate credentials in separate try-catch"},
            ],
            "touched_files": ["auth/login.py"],
        }
    )
    _run(
        server.diagnose_code(
            ctx=StubLLM([payload]),
            problem_description="golden api",
            logs="none",
            code_chunks=[],
            trace_id=trace_id,
            schema_version="2.0",
        )
    )


def test_fastapi_timeline_endpoint_returns_events(visualizer_api_app):
    """Test 17 — FastAPI timeline endpoint returns events payload."""
    trace_id = "trace-api-17"
    _create_trace(trace_id)

    client = TestClient(visualizer_api_app)
    response = client.get(f"/api/timeline/{trace_id}")

    assert response.status_code == 200
    data = response.json()
    assert data["trace_id"] == trace_id
    assert "events" in data
    assert len(data["events"]) >= 6


def test_fastapi_diff_endpoint_returns_differences(visualizer_api_app):
    """Test 18 — FastAPI diff endpoint detects differences."""
    trace_a = "trace-api-18-a"
    trace_b = "trace-api-18-b"

    payload_a = json.dumps(
        {
            "reproduction": "r-a",
            "location": "a.py:1",
            "analysis": "a",
            "variants": [{"name": "A", "description": "d"}],
            "touched_files": ["a.py"],
        }
    )
    payload_b = json.dumps(
        {
            "reproduction": "r-b",
            "location": "b.py:1",
            "analysis": "b",
            "variants": [{"name": "B", "description": "d"}],
            "touched_files": ["b.py"],
        }
    )

    _run(
        server.diagnose_code(
            ctx=StubLLM([payload_a]),
            problem_description="api diff",
            logs="none",
            code_chunks=[],
            trace_id=trace_a,
            schema_version="2.0",
        )
    )
    _run(
        server.diagnose_code(
            ctx=StubLLM([payload_b]),
            problem_description="api diff",
            logs="none",
            code_chunks=[],
            trace_id=trace_b,
            schema_version="2.0",
        )
    )

    client = TestClient(visualizer_api_app)
    response = client.get(f"/api/diff/{trace_a}/{trace_b}")

    assert response.status_code == 200
    data = response.json()
    assert data["same"] is False
    assert data["differences"] != []


def test_fastapi_golden_endpoint_returns_case_rows(visualizer_api_app):
    """Test 20 — Golden API returns list of cases with skill/case/trace_id."""
    _create_trace_matching_diagnose_golden("trace-api-20")

    client = TestClient(visualizer_api_app)
    response = client.get("/api/golden")

    assert response.status_code == 200
    data = response.json()
    assert isinstance(data, list)
    assert len(data) > 0
    first = data[0]
    assert "skill" in first
    assert "case" in first
    assert "trace_id" in first


def test_fastapi_behavior_endpoint_returns_event_types(visualizer_api_app):
    """Test 22 — Behavior API returns observe events with event_type."""
    trace_id = "trace-api-22"
    _create_trace(trace_id)

    client = TestClient(visualizer_api_app)
    response = client.get(f"/api/behavior/{trace_id}")

    assert response.status_code == 200
    data = response.json()
    assert isinstance(data.get("events"), list)
    assert len(data["events"]) > 0
    assert "event_type" in data["events"][0]
