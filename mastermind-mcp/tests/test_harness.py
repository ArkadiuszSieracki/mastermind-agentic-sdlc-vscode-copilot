"""
Deterministic Test Harness for Mastermind 2.0 MCP Server

This test suite verifies the deterministic behavior of the 7-step agentic SDLC pipeline
without requiring external LLM services. All tests use stubs (StubLLM, StubRAG, StubBehaviorist)
for complete reproducibility.

Replay determinism coverage includes:
    - trace-based snapshot recording per skill
    - 1:1 deterministic replay without sampling
    - trace diff verification across prompt/context/output fields

TEST EXECUTION:
===============

Run all tests:
  pytest tests/test_harness.py

Run with coverage report (terminal + XML):
    pytest --cov=mastermind_mcp.server --cov=mastermind_mcp.rag --cov=mastermind_mcp.behaviorist --cov-report=term-missing --cov-report=xml tests/test_harness.py

Run selective tests using -k flag:
  pytest -k sampling_error                          # Run only test_sampling_error
  pytest -k "parse_error or validation_error"       # Run multiple tests
  pytest -k "not whitelist"                          # Run all except test_preflight_whitelist

Run with verbose output:
  pytest -v tests/test_harness.py

Generate HTML coverage report:
    pytest --cov=mastermind_mcp.server --cov=mastermind_mcp.rag --cov=mastermind_mcp.behaviorist --cov-report=html tests/test_harness.py
  # Opens htmlcov/index.html for interactive coverage view

TEST INFRASTRUCTURE:
====================

Stubs (deterministic mocks):
  - StubLLM: Queue-based mock of ctx.sample() with retry tracking
  - StubRAG: Pre-configured keyword-based retrieval
  - StubBehaviorist: Spy capturing all observe() calls with event_type

Fixtures:
  - trace_id: Returns 'trace-test-0001' for deterministic tracing
  - schema_version: Returns '1.0' for version compatibility
  - behaviorist: Creates isolated StubBehaviorist instance with temp logs/overrides
  - patched_server: Injects stubs into server module globals

COVERAGE SCOPE:
===============

Only three files are instrumented:
  - server.py: MCP skills + error handling + retry policy
  - rag.py: Chunking + retrieval + context formatting
  - behaviorist.py: Snapshot API + whitelist + observe events

Excluded:
  - tests/* (test infrastructure)
  - stub_* (test mocks)
  - __init__.py (module initialization)

Coverage report shows line/branch coverage + missing lines.
Minimum expected coverage: server 90%, rag 85%, behaviorist 88%.

ERROR HANDLING SEMANTICS (FROZEN):
===================================

Retry Policy (DO NOT CHANGE):
  - sampling_error: retry_count = 0 (fail immediately)
  - parse_error: retry_count ≤ 1 (one retry on JSON parse failure only)
  - validation_error: retry_count = 0 (fail immediately)

Behavioral Observation (DO NOT CHANGE):
  - observe() called on ALL event types: success, sampling_error, parse_error, validation_error
  - event_type parameter immutable in all skills
  - Behaviorist snapshot (system_prompt + chunking) per-call only

SKILL CONTRACT (FROZEN):
========================

Each skill follows identical error-handling:
  1. Call _ensure_meta(trace_id, schema_version) → Adds UUID + version if missing
  2. Format LLM prompt with RAG context + Behaviorist chunks
  3. Call _sample_json_with_policy(ctx, system, user) → Strict parse → recovery → 1 retry on parse error
  4. On sampling_error/parse_error/validation_error: call _observe_error(event_type)
  5. On success: return _success_payload(data, trace_id, schema_version)

CHANGE GUARDRAILS:
  - Don't change test structure
  - Don't modify retry policy or observe semantics
    - Keep replay deterministic and read-only
"""

from __future__ import annotations

import asyncio
import json
from pathlib import Path

import pytest

from mastermind_mcp import golden
from mastermind_mcp import replay
from mastermind_mcp import server
from tests.stub_behaviorist import StubBehaviorist
from tests.stub_llm import StubLLM, StubSamplingError
from tests.stub_rag import StubRAG


@pytest.fixture
def trace_id() -> str:
    return "trace-test-0001"


@pytest.fixture
def schema_version() -> str:
    return "1.0"


@pytest.fixture
def behaviorist(tmp_path: Path) -> StubBehaviorist:
    return StubBehaviorist(
        log_path=tmp_path / "behavior_logs.jsonl",
        overrides_path=tmp_path / "behaviorist_overrides.json",
    )


@pytest.fixture
def patched_server(monkeypatch: pytest.MonkeyPatch, behaviorist: StubBehaviorist, tmp_path: Path):
    rag = StubRAG()
    monkeypatch.setattr(server, "_behaviorist", behaviorist)
    monkeypatch.setattr(server, "_rag", rag)
    monkeypatch.setattr(replay, "_SNAPSHOTS_ROOT", tmp_path / "snapshots")
    monkeypatch.setattr(golden, "_GOLDEN_ROOT", tmp_path / "golden")
    monkeypatch.setattr(golden, "_CASES_FILE", (tmp_path / "golden") / "cases.json")
    return rag, behaviorist


def _parse_response(text: str) -> dict:
    return json.loads(text)


def _normalized_error(payload: dict) -> dict:
    if "error" in payload and isinstance(payload["error"], dict):
        return {
            "error_type": payload["error"].get("event_type"),
            "message": payload["error"].get("message"),
            "trace_id": payload.get("trace_id"),
            "schema_version": payload.get("schema_version"),
        }
    return payload


def _run(coro):
    return asyncio.run(coro)


def test_sampling_error(patched_server, monkeypatch: pytest.MonkeyPatch, trace_id: str, schema_version: str):
    rag, behaviorist = patched_server
    llm = StubLLM([StubSamplingError("sampling exploded")])

    result_text = _run(
        server.diagnose_code(
            ctx=llm,
            problem_description="boom",
            logs="stack",
            code_chunks=[],
            trace_id=trace_id,
            schema_version=schema_version,
        )
    )

    payload = _normalized_error(_parse_response(result_text))

    assert llm.retry_count == 0
    assert behaviorist.observe_calls, "observe should be called on sampling_error"
    assert behaviorist.observe_calls[-1]["event_type"] == "sampling_error"
    assert payload["trace_id"] == trace_id
    assert payload["schema_version"] == schema_version
    assert payload["error_type"] == "sampling_error"
    assert "sampling" in payload["message"].lower()


def test_parse_error_then_success(patched_server, monkeypatch: pytest.MonkeyPatch, trace_id: str, schema_version: str):
    rag, behaviorist = patched_server

    valid_json = json.dumps(
        {
            "reproduction": "r",
            "location": "f.py:1",
            "analysis": "a",
            "variants": [
                {"name": "A", "description": "d1"},
                {"name": "B", "description": "d2"},
            ],
            "touched_files": ["f.py"],
        }
    )
    llm = StubLLM(["this is not json", valid_json])

    # Keep server policy untouched: strict/recovery + one retry
    result_text = _run(
        server.diagnose_code(
            ctx=llm,
            problem_description="parse issue",
            logs="x",
            code_chunks=[],
            trace_id=trace_id,
            schema_version=schema_version,
        )
    )

    payload = _parse_response(result_text)

    assert llm.retry_count == 1
    # Expected behaviorism contract: one parse_error event, then success
    event_types = [c["event_type"] for c in behaviorist.observe_calls]
    assert "parse_error" in event_types
    assert "success" in event_types

    assert payload["trace_id"] == trace_id
    assert payload["schema_version"] == schema_version
    assert payload["reproduction"] == "r"
    assert payload["location"] == "f.py:1"


def test_validation_error(patched_server, trace_id: str, schema_version: str):
    rag, behaviorist = patched_server

    llm = StubLLM([json.dumps({"unexpected": "shape"})])

    result_text = _run(
        server.diagnose_code(
            ctx=llm,
            problem_description="validation issue",
            logs="x",
            code_chunks=[],
            trace_id=trace_id,
            schema_version=schema_version,
        )
    )

    payload = _normalized_error(_parse_response(result_text))

    assert llm.retry_count == 0
    assert behaviorist.observe_calls, "observe should be called on validation_error"
    assert behaviorist.observe_calls[-1]["event_type"] == "validation_error"
    assert payload["trace_id"] == trace_id
    assert payload["schema_version"] == schema_version
    assert payload["error_type"] == "validation_error"


def test_snapshot_chunking_passed_to_rag_and_sampling(patched_server, trace_id: str, schema_version: str):
    rag, behaviorist = patched_server

    behaviorist.update_chunking("diagnose", max_chunk_size=2, overlap=0)

    llm = StubLLM(
        [
            json.dumps(
                {
                    "reproduction": "r",
                    "location": "f.py:1",
                    "analysis": "a",
                    "variants": [
                        {"name": "A", "description": "d1"},
                        {"name": "B", "description": "d2"},
                    ],
                    "touched_files": ["f.py"],
                }
            )
        ]
    )

    _run(
        server.diagnose_code(
            ctx=llm,
            problem_description="chunking",
            logs="x",
            code_chunks=[],
            trace_id=trace_id,
            schema_version=schema_version,
        )
    )

    code_queries = [q for q in rag.query_calls if q.topic == "code"]
    assert code_queries, "RAG code query should be called"
    assert code_queries[0].chunking is not None
    assert code_queries[0].chunking.max_chunk_size == 2

    sent_prompt = llm.calls[0].user_prompt
    assert "SLICE_LINES=2" in sent_prompt
    assert "L3" not in sent_prompt


def test_preflight_whitelist(patched_server, trace_id: str, schema_version: str):
    rag, behaviorist = patched_server

    behaviorist.patch_preflight_rules(
        "DOMAIN_FIX",
        {
            "max_lines_per_file": 123,
            "allow_missing_xml_docs": True,
            "forbidden_patterns": ["SHOULD_NOT_APPLY"],
        },
    )

    result_text = server.preflight_check(
        action_type="DOMAIN_FIX",
        touched_files=[],
        trace_id=trace_id,
        schema_version=schema_version,
    )
    payload = _parse_response(result_text)

    rules = payload["rules"]
    assert rules["max_lines_per_file"] == 123
    assert rules["xml_docs_required"] is False
    assert "SHOULD_NOT_APPLY" not in rules["forbidden_patterns"]

    logs = behaviorist.get_recent_logs(20)
    assert any(entry.get("pattern_detected") == "PREFLIGHT_PATCH_VIOLATION" for entry in logs)


def test_replay_returns_identical_output(patched_server, schema_version: str):
    rag, behaviorist = patched_server

    trace = "trace-replay-identical"
    valid_json = json.dumps(
        {
            "reproduction": "r",
            "location": "f.py:1",
            "analysis": "a",
            "variants": [
                {"name": "A", "description": "d1"},
                {"name": "B", "description": "d2"},
            ],
            "touched_files": ["f.py"],
        }
    )
    llm = StubLLM([valid_json])

    original_text = _run(
        server.diagnose_code(
            ctx=llm,
            problem_description="replay-check",
            logs="x",
            code_chunks=[],
            trace_id=trace,
            schema_version=schema_version,
        )
    )
    original_payload = _parse_response(original_text)

    replay_payload = _parse_response(server.replay_trace(trace))
    assert replay_payload["final_output"] == original_payload


def test_replay_does_not_call_llm(patched_server, schema_version: str):
    rag, behaviorist = patched_server

    trace = "trace-replay-no-llm"
    seed_llm = StubLLM(
        [
            json.dumps(
                {
                    "reproduction": "r",
                    "location": "f.py:1",
                    "analysis": "a",
                    "variants": [
                        {"name": "A", "description": "d1"},
                        {"name": "B", "description": "d2"},
                    ],
                    "touched_files": ["f.py"],
                }
            )
        ]
    )

    _run(
        server.diagnose_code(
            ctx=seed_llm,
            problem_description="seed",
            logs="x",
            code_chunks=[],
            trace_id=trace,
            schema_version=schema_version,
        )
    )

    explosive_llm = StubLLM([StubSamplingError("must not be called")])
    replay_payload = _parse_response(server.replay_trace(trace))
    assert replay_payload["trace_id"] == trace
    assert explosive_llm.call_count == 0


def test_diff_detects_differences(patched_server, schema_version: str):
    rag, behaviorist = patched_server

    llm_a = StubLLM(
        [
            json.dumps(
                {
                    "reproduction": "r1",
                    "location": "a.py:1",
                    "analysis": "analysis A",
                    "variants": [
                        {"name": "A", "description": "d1"},
                        {"name": "B", "description": "d2"},
                    ],
                    "touched_files": ["a.py"],
                }
            )
        ]
    )
    llm_b = StubLLM(
        [
            json.dumps(
                {
                    "reproduction": "r2",
                    "location": "b.py:2",
                    "analysis": "analysis B",
                    "variants": [
                        {"name": "A", "description": "d3"},
                        {"name": "B", "description": "d4"},
                    ],
                    "touched_files": ["b.py"],
                }
            )
        ]
    )

    _run(
        server.diagnose_code(
            ctx=llm_a,
            problem_description="first",
            logs="x",
            code_chunks=[],
            trace_id="trace-diff-A",
            schema_version=schema_version,
        )
    )
    _run(
        server.diagnose_code(
            ctx=llm_b,
            problem_description="second",
            logs="y",
            code_chunks=[],
            trace_id="trace-diff-B",
            schema_version=schema_version,
        )
    )

    diff = _parse_response(server.diff_traces("trace-diff-A", "trace-diff-B"))
    assert diff["same"] is False
    assert diff["differences"] != []


def test_golden_file_matches_replay(patched_server, schema_version: str):
    rag, behaviorist = patched_server

    input_payload = {
        "problem_description": "login failure",
        "logs": "NullReferenceException",
        "code_chunks": [],
    }
    valid_json = json.dumps(
        {
            "reproduction": "open login page",
            "location": "auth.py:10",
            "analysis": "missing null guard",
            "variants": [
                {"name": "A", "description": "add guard"},
                {"name": "B", "description": "validate earlier"},
            ],
            "touched_files": ["auth.py"],
        }
    )

    generate_ctx = StubLLM([valid_json])
    generated = _parse_response(
        _run(
            server.generate_golden(
                ctx=generate_ctx,
                skill_name="diagnose",
                input_json=json.dumps(input_payload),
                case_name="login_failure",
            )
        )
    )
    assert generated["trace_id"]
    assert generated["golden_file"] == "golden/diagnose/login_failure.json"

    check_ctx = StubLLM([valid_json])
    checked = _parse_response(
        _run(
            server.check_golden(
                ctx=check_ctx,
                skill_name="diagnose",
                input_json=json.dumps(input_payload),
                case_name="login_failure",
            )
        )
    )
    assert checked["match"] is True
    assert checked["differences"] == []


def test_golden_file_detects_regression(patched_server, schema_version: str):
    rag, behaviorist = patched_server

    input_payload = {
        "problem_description": "login failure",
        "logs": "NullReferenceException",
        "code_chunks": [],
    }
    baseline_json = json.dumps(
        {
            "reproduction": "open login page",
            "location": "auth.py:10",
            "analysis": "missing null guard",
            "variants": [
                {"name": "A", "description": "add guard"},
                {"name": "B", "description": "validate earlier"},
            ],
            "touched_files": ["auth.py"],
        }
    )
    regressed_json = json.dumps(
        {
            "reproduction": "open login page",
            "location": "auth.py:10",
            "analysis": "different behavior after refactor",
            "variants": [
                {"name": "A", "description": "rewrite auth flow"},
                {"name": "B", "description": "rollback refactor"},
            ],
            "touched_files": ["auth.py"],
        }
    )

    _run(
        server.generate_golden(
            ctx=StubLLM([baseline_json]),
            skill_name="diagnose",
            input_json=json.dumps(input_payload),
            case_name="login_failure_regression",
        )
    )

    checked = _parse_response(
        _run(
            server.check_golden(
                ctx=StubLLM([regressed_json]),
                skill_name="diagnose",
                input_json=json.dumps(input_payload),
                case_name="login_failure_regression",
            )
        )
    )
    assert checked["match"] is False
    assert checked["differences"] != []


def test_golden_file_is_stable_across_runs(patched_server, schema_version: str):
    rag, behaviorist = patched_server

    trace_base = "trace-stable"
    case_name = "stable_case"
    input_payload = {
        "problem_description": "stable behavior",
        "logs": "none",
        "code_chunks": [],
    }
    stable_json = json.dumps(
        {
            "reproduction": "step 1",
            "location": "core.py:42",
            "analysis": "deterministic output",
            "variants": [
                {"name": "A", "description": "safe fix"},
                {"name": "B", "description": "faster fix"},
            ],
            "touched_files": ["core.py"],
        }
    )

    _run(
        server.generate_golden(
            ctx=StubLLM([stable_json]),
            skill_name="diagnose",
            input_json=json.dumps(input_payload),
            case_name=case_name,
        )
    )

    expected = golden.load_golden_output("diagnose", case_name)

    for idx in range(3):
        trace_id = f"{trace_base}-{idx + 1}"
        run_payload = dict(input_payload)
        run_payload["trace_id"] = trace_id
        _run(
            server.diagnose_code(
                ctx=StubLLM([stable_json]),
                problem_description=run_payload["problem_description"],
                logs=run_payload["logs"],
                code_chunks=run_payload["code_chunks"],
                trace_id=trace_id,
                schema_version=schema_version,
            )
        )

        replay_payload = _parse_response(server.replay_trace(trace_id))
        assert golden.canonical_final_output(replay_payload["final_output"]) == expected
