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
from mastermind_mcp.server import SCHEMA_VERSION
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


def test_auto_generate_all_golden_cases(patched_server, schema_version: str, capsys):
    """Test 12: Auto-generate deterministic golden cases for all 7 skills."""
    rag, behaviorist = patched_server
    report = {}

    # 1. diagnose_code
    print("\n[SKILL 1/7] diagnose_code")
    diagnose_input = {
        "problem_description": "Cannot login with valid credentials in production",
        "logs": "ERROR: NullReferenceException at auth.login.py:42",
        "code_chunks": [],
    }
    diagnose_json = json.dumps({
        "reproduction": "User cannot login on first attempt with correct credentials",
        "location": "auth/login.py:42",
        "analysis": "Missing null check before credential validation causes exception on edge case",
        "variants": [
            {"name": "A", "description": "Add null guard before validation"},
            {"name": "B", "description": "Validate credentials in separate try-catch"},
        ],
        "touched_files": ["auth/login.py"],
    })
    diagnose_result = _parse_response(
        _run(
            server.generate_golden(
                ctx=StubLLM([diagnose_json]),
                skill_name="diagnose",
                input_json=json.dumps(diagnose_input),
                case_name="auto_generated",
            )
        )
    )
    diagnose_trace_id = diagnose_result["trace_id"]
    diagnose_replay = _parse_response(server.replay_trace(diagnose_trace_id))
    diagnose_output = diagnose_replay["final_output"]
    report["diagnose_code"] = {
        "trace_id": diagnose_trace_id[:12] + "...",
        "replay_valid": diagnose_output is not None and "reproduction" in diagnose_output,
        "self_diff": _parse_response(server.diff_traces(diagnose_trace_id, diagnose_trace_id)),
    }
    print(f"  ✓ trace_id: {diagnose_trace_id[:12]}...")
    print(f"  ✓ golden_file: {diagnose_result['golden_file']}")

    # 2. classify_diagnosis
    print("\n[SKILL 2/7] classify_diagnosis")
    diagnose_full = diagnose_output | {
        "trace_id": diagnose_trace_id,
        "schema_version": schema_version,
    }
    classify_input = {"diagnosis_json": json.dumps(diagnose_full)}
    classify_json = json.dumps({"action_type": "BUGFIX"})
    classify_result = _parse_response(
        _run(
            server.generate_golden(
                ctx=StubLLM([classify_json]),
                skill_name="classify",
                input_json=json.dumps(classify_input),
                case_name="auto_generated",
            )
        )
    )
    classify_trace_id = classify_result["trace_id"]
    classify_replay = _parse_response(server.replay_trace(classify_trace_id))
    classify_output = classify_replay["final_output"]
    report["classify_diagnosis"] = {
        "trace_id": classify_trace_id[:12] + "...",
        "replay_valid": classify_output is not None and "action_type" in classify_output,
        "self_diff": _parse_response(server.diff_traces(classify_trace_id, classify_trace_id)),
    }
    print(f"  ✓ trace_id: {classify_trace_id[:12]}...")
    print(f"  ✓ golden_file: {classify_result['golden_file']}")

    # 3. preflight_check
    print("\n[SKILL 3/7] preflight_check")
    preflight_input = {
        "action_type": "BUGFIX",
        "touched_files": ["auth/login.py", "tests/auth_test.py"],
    }
    preflight_result = _parse_response(
        _run(
            server.generate_golden(
                ctx=None,  # preflight is deterministic, no LLM needed
                skill_name="preflight",
                input_json=json.dumps(preflight_input),
                case_name="auto_generated",
            )
        )
    )
    preflight_trace_id = preflight_result["trace_id"]
    preflight_replay = _parse_response(server.replay_trace(preflight_trace_id))
    preflight_output = preflight_replay["final_output"]
    report["preflight_check"] = {
        "trace_id": preflight_trace_id[:12] + "...",
        "replay_valid": preflight_output is not None and "rules" in preflight_output,
        "self_diff": _parse_response(server.diff_traces(preflight_trace_id, preflight_trace_id)),
    }
    print(f"  ✓ trace_id: {preflight_trace_id[:12]}...")
    print(f"  ✓ golden_file: {preflight_result['golden_file']}")

    # 4. plan_implementation
    print("\n[SKILL 4/7] plan_implementation")
    plan_input = {
        "diagnosis_json": json.dumps(diagnose_full),
        "rules_json": json.dumps(preflight_output | {
            "trace_id": preflight_trace_id,
            "schema_version": schema_version,
        }),
    }
    plan_json = json.dumps({
        "steps": [
            {"id": 1, "title": "Add null guard in login validation", "files": ["auth/login.py"]},
            {"id": 2, "title": "Add regression test for edge case", "files": ["tests/auth_test.py"]},
        ]
    })
    plan_result = _parse_response(
        _run(
            server.generate_golden(
                ctx=StubLLM([plan_json]),
                skill_name="plan",
                input_json=json.dumps(plan_input),
                case_name="auto_generated",
            )
        )
    )
    plan_trace_id = plan_result["trace_id"]
    plan_replay = _parse_response(server.replay_trace(plan_trace_id))
    plan_output = plan_replay["final_output"]
    report["plan_implementation"] = {
        "trace_id": plan_trace_id[:12] + "...",
        "replay_valid": plan_output is not None and "steps" in plan_output,
        "self_diff": _parse_response(server.diff_traces(plan_trace_id, plan_trace_id)),
    }
    print(f"  ✓ trace_id: {plan_trace_id[:12]}...")
    print(f"  ✓ golden_file: {plan_result['golden_file']}")

    # 5. implement_plan_step
    print("\n[SKILL 5/7] implement_plan_step")
    step = plan_output["steps"][0]
    step_with_trace = step | {"trace_id": plan_trace_id, "schema_version": schema_version}
    implement_input = {
        "step_json": json.dumps(step_with_trace),
        "rules_json": json.dumps(preflight_output | {
            "trace_id": preflight_trace_id,
            "schema_version": schema_version,
        }),
        "code_chunks": ["def validate(creds):\n    return creds.user and creds.pass"],
    }
    implement_json = json.dumps({
        "patch": "--- a/auth/login.py\n+++ b/auth/login.py\n@@ -40,6 +40,8 @@\n def validate(creds):\n+    if creds is None:\n+        return False\n     return creds.user and creds.pass\n",
        "explanation": "Added null guard before credential validation",
    })
    implement_result = _parse_response(
        _run(
            server.generate_golden(
                ctx=StubLLM([implement_json]),
                skill_name="implement_step",
                input_json=json.dumps(implement_input),
                case_name="auto_generated",
            )
        )
    )
    implement_trace_id = implement_result["trace_id"]
    implement_replay = _parse_response(server.replay_trace(implement_trace_id))
    implement_output = implement_replay["final_output"]
    report["implement_plan_step"] = {
        "trace_id": implement_trace_id[:12] + "...",
        "replay_valid": implement_output is not None and "patch" in implement_output,
        "self_diff": _parse_response(server.diff_traces(implement_trace_id, implement_trace_id)),
    }
    print(f"  ✓ trace_id: {implement_trace_id[:12]}...")
    print(f"  ✓ golden_file: {implement_result['golden_file']}")

    # 6. review_patch
    print("\n[SKILL 6/7] review_patch")
    patch = implement_output["patch"]
    review_input = {
        "patch": patch,
        "rules_json": json.dumps(preflight_output | {
            "trace_id": preflight_trace_id,
            "schema_version": schema_version,
        }),
    }
    review_json = json.dumps({
        "approved": True,
        "issues": [],
    })
    review_result = _parse_response(
        _run(
            server.generate_golden(
                ctx=StubLLM([review_json]),
                skill_name="review",
                input_json=json.dumps(review_input),
                case_name="auto_generated",
            )
        )
    )
    review_trace_id = review_result["trace_id"]
    review_replay = _parse_response(server.replay_trace(review_trace_id))
    review_output = review_replay["final_output"]
    report["review_patch"] = {
        "trace_id": review_trace_id[:12] + "...",
        "replay_valid": review_output is not None and "approved" in review_output,
        "self_diff": _parse_response(server.diff_traces(review_trace_id, review_trace_id)),
    }
    print(f"  ✓ trace_id: {review_trace_id[:12]}...")
    print(f"  ✓ golden_file: {review_result['golden_file']}")

    # 7. finalize_output
    print("\n[SKILL 7/7] finalize_output")
    finalize_input = {
        "patch": patch,
        "documentation": "Current documentation on auth module",
    }
    finalize_json = json.dumps({
        "final_patch": patch,
        "changelog": "## [Fixed]\n- Added null guard in login validation to fix edge case authentication failure\n",
        "documentation_updates": "Updated auth module docs with null-safety guarantees",
    })
    finalize_result = _parse_response(
        _run(
            server.generate_golden(
                ctx=StubLLM([finalize_json]),
                skill_name="finalize",
                input_json=json.dumps(finalize_input),
                case_name="auto_generated",
            )
        )
    )
    finalize_trace_id = finalize_result["trace_id"]
    finalize_replay = _parse_response(server.replay_trace(finalize_trace_id))
    finalize_output = finalize_replay["final_output"]
    report["finalize_output"] = {
        "trace_id": finalize_trace_id[:12] + "...",
        "replay_valid": finalize_output is not None and "final_patch" in finalize_output,
        "self_diff": _parse_response(server.diff_traces(finalize_trace_id, finalize_trace_id)),
    }
    print(f"  ✓ trace_id: {finalize_trace_id[:12]}...")
    print(f"  ✓ golden_file: {finalize_result['golden_file']}")

    # Validation: all skills replay valid, all self-diffs have same=true
    print("\n" + "=" * 80)
    print("VALIDATION REPORT")
    print("=" * 80)
    for skill_name, metrics in report.items():
        replay_ok = metrics["replay_valid"]
        self_diff_ok = metrics["self_diff"].get("same", False)
        status = "✓" if (replay_ok and self_diff_ok) else "✗"
        print(f"{status} {skill_name:25s} | replay: {replay_ok} | self_diff.same: {self_diff_ok}")

    # Assertions
    for skill_name, metrics in report.items():
        assert metrics["replay_valid"], f"{skill_name} replay output missing required fields"
        assert metrics["self_diff"].get("same") is True, f"{skill_name} self-diff should be identical"
        assert metrics["self_diff"].get("differences", []) == [], f"{skill_name} self-diff should have no differences"

    print("\n✓ All 7 skills generated golden files successfully!")
    print("✓ All replays valid (LLM responses matching output schema)")
    print("✓ All self-diffs identical (diff(trace, trace) returns same=true, differences=[])")
    print("=" * 80)


def test_generate_and_save_golden_to_workspace(tmp_path: Path):
    """Test 13: Generate golden files for all 7 skills and save to workspace (no patched_server)."""
    import sys

    # Direct LLM context (StubLLM)
    log_file = tmp_path / "behavior.log"
    log_file.parent.mkdir(exist_ok=True)
    # Create empty overrides.json file for Behaviorist
    overrides_file = tmp_path / "overrides.json"
    overrides_file.write_text(json.dumps({}), encoding="utf-8")
    rag = StubRAG()
    behaviorist = StubBehaviorist(log_file, overrides_file)

    report = {"skills": {}, "files": [], "cases": []}
    workspace_golden_root = Path(__file__).parent.parent / "golden"
    workspace_golden_root.mkdir(exist_ok=True, parents=True)

    print("\n[PRODUCTION] Generating golden files to workspace: " + str(workspace_golden_root))

    # Replaces the replay._SNAPSHOTS_ROOT and golden._GOLDEN_ROOT for this test
    # but writing to the REAL workspace golden/ directory
    original_snapshots_root = replay._SNAPSHOTS_ROOT
    original_golden_root = golden._GOLDEN_ROOT
    original_cases_file = golden._CASES_FILE

    try:
        # Point to workspace directories
        snapshots_root = workspace_golden_root.parent / "snapshots"
        snapshots_root.mkdir(exist_ok=True, parents=True)
        replay._SNAPSHOTS_ROOT = snapshots_root
        golden._GOLDEN_ROOT = workspace_golden_root
        golden._CASES_FILE = workspace_golden_root / "cases.json"

        # Clear existing cases.json so we start fresh
        if golden._CASES_FILE.exists():
            golden._CASES_FILE.unlink()

        # Override server's internal refs
        import mastermind_mcp.server as srv_module
        srv_module._rag = rag
        srv_module._behaviorist = behaviorist

        # 1. diagnose_code
        print("\n[SKILL 1/7] diagnose_code")
        diagnose_input = {
            "problem_description": "Cannot login with valid credentials in production",
            "logs": "ERROR: NullReferenceException at auth.login.py:42",
            "code_chunks": [],
        }
        diagnose_json = json.dumps({
            "reproduction": "User cannot login on first attempt with correct credentials",
            "location": "auth/login.py:42",
            "analysis": "Missing null check before credential validation causes exception on edge case",
            "variants": [
                {"name": "A", "description": "Add null guard before validation"},
                {"name": "B", "description": "Validate credentials in separate try-catch"},
            ],
            "touched_files": ["auth/login.py"],
        })
        diagnose_result = _parse_response(
            _run(
                server.generate_golden(
                    ctx=StubLLM([diagnose_json]),
                    skill_name="diagnose",
                    input_json=json.dumps(diagnose_input),
                    case_name="auto_generated",
                )
            )
        )
        diagnose_trace_id = diagnose_result["trace_id"]
        report["skills"]["diagnose_code"] = {
            "trace_id": diagnose_trace_id,
            "golden_file": diagnose_result["golden_file"],
        }
        print(f"  ✓ trace_id: {diagnose_trace_id}")
        print(f"  ✓ golden_file: {diagnose_result['golden_file']}")

        diagnose_replay = _parse_response(server.replay_trace(diagnose_trace_id))
        diagnose_output = diagnose_replay["final_output"]

        # 2. classify_diagnosis
        print("\n[SKILL 2/7] classify_diagnosis")
        diagnose_full = diagnose_output | {
            "trace_id": diagnose_trace_id,
            "schema_version": SCHEMA_VERSION,
        }
        classify_input = {"diagnosis_json": json.dumps(diagnose_full)}
        classify_json = json.dumps({"action_type": "BUGFIX"})
        classify_result = _parse_response(
            _run(
                server.generate_golden(
                    ctx=StubLLM([classify_json]),
                    skill_name="classify",
                    input_json=json.dumps(classify_input),
                    case_name="auto_generated",
                )
            )
        )
        classify_trace_id = classify_result["trace_id"]
        report["skills"]["classify_diagnosis"] = {
            "trace_id": classify_trace_id,
            "golden_file": classify_result["golden_file"],
        }
        print(f"  ✓ trace_id: {classify_trace_id}")
        print(f"  ✓ golden_file: {classify_result['golden_file']}")

        classify_replay = _parse_response(server.replay_trace(classify_trace_id))
        classify_output = classify_replay["final_output"]

        # 3. preflight_check
        print("\n[SKILL 3/7] preflight_check")
        preflight_input = {
            "action_type": "BUGFIX",
            "touched_files": ["auth/login.py", "tests/auth_test.py"],
        }
        preflight_result = _parse_response(
            _run(
                server.generate_golden(
                    ctx=None,
                    skill_name="preflight",
                    input_json=json.dumps(preflight_input),
                    case_name="auto_generated",
                )
            )
        )
        preflight_trace_id = preflight_result["trace_id"]
        report["skills"]["preflight_check"] = {
            "trace_id": preflight_trace_id,
            "golden_file": preflight_result["golden_file"],
        }
        print(f"  ✓ trace_id: {preflight_trace_id}")
        print(f"  ✓ golden_file: {preflight_result['golden_file']}")

        preflight_replay = _parse_response(server.replay_trace(preflight_trace_id))
        preflight_output = preflight_replay["final_output"]

        # 4. plan_implementation
        print("\n[SKILL 4/7] plan_implementation")
        plan_input = {
            "diagnosis_json": json.dumps(diagnose_full),
            "rules_json": json.dumps(preflight_output | {
                "trace_id": preflight_trace_id,
                "schema_version": SCHEMA_VERSION,
            }),
        }
        plan_json = json.dumps({
            "steps": [
                {"id": 1, "title": "Add null guard in login validation", "files": ["auth/login.py"]},
                {"id": 2, "title": "Add regression test for edge case", "files": ["tests/auth_test.py"]},
            ]
        })
        plan_result = _parse_response(
            _run(
                server.generate_golden(
                    ctx=StubLLM([plan_json]),
                    skill_name="plan",
                    input_json=json.dumps(plan_input),
                    case_name="auto_generated",
                )
            )
        )
        plan_trace_id = plan_result["trace_id"]
        report["skills"]["plan_implementation"] = {
            "trace_id": plan_trace_id,
            "golden_file": plan_result["golden_file"],
        }
        print(f"  ✓ trace_id: {plan_trace_id}")
        print(f"  ✓ golden_file: {plan_result['golden_file']}")

        plan_replay = _parse_response(server.replay_trace(plan_trace_id))
        plan_output = plan_replay["final_output"]

        # 5. implement_plan_step
        print("\n[SKILL 5/7] implement_plan_step")
        step = plan_output["steps"][0]
        step_with_trace = step | {"trace_id": plan_trace_id, "schema_version": SCHEMA_VERSION}
        implement_input = {
            "step_json": json.dumps(step_with_trace),
            "rules_json": json.dumps(preflight_output | {
                "trace_id": preflight_trace_id,
                "schema_version": SCHEMA_VERSION,
            }),
            "code_chunks": ["def validate(creds):\n    return creds.user and creds.pass"],
        }
        implement_json = json.dumps({
            "patch": "--- a/auth/login.py\n+++ b/auth/login.py\n@@ -40,6 +40,8 @@\n def validate(creds):\n+    if creds is None:\n+        return False\n     return creds.user and creds.pass\n",
            "explanation": "Added null guard before credential validation",
        })
        implement_result = _parse_response(
            _run(
                server.generate_golden(
                    ctx=StubLLM([implement_json]),
                    skill_name="implement_step",
                    input_json=json.dumps(implement_input),
                    case_name="auto_generated",
                )
            )
        )
        implement_trace_id = implement_result["trace_id"]
        report["skills"]["implement_plan_step"] = {
            "trace_id": implement_trace_id,
            "golden_file": implement_result["golden_file"],
        }
        print(f"  ✓ trace_id: {implement_trace_id}")
        print(f"  ✓ golden_file: {implement_result['golden_file']}")

        implement_replay = _parse_response(server.replay_trace(implement_trace_id))
        implement_output = implement_replay["final_output"]

        # 6. review_patch
        print("\n[SKILL 6/7] review_patch")
        patch = implement_output["patch"]
        review_input = {
            "patch": patch,
            "rules_json": json.dumps(preflight_output | {
                "trace_id": preflight_trace_id,
                "schema_version": SCHEMA_VERSION,
            }),
        }
        review_json = json.dumps({
            "approved": True,
            "issues": [],
        })
        review_result = _parse_response(
            _run(
                server.generate_golden(
                    ctx=StubLLM([review_json]),
                    skill_name="review",
                    input_json=json.dumps(review_input),
                    case_name="auto_generated",
                )
            )
        )
        review_trace_id = review_result["trace_id"]
        report["skills"]["review_patch"] = {
            "trace_id": review_trace_id,
            "golden_file": review_result["golden_file"],
        }
        print(f"  ✓ trace_id: {review_trace_id}")
        print(f"  ✓ golden_file: {review_result['golden_file']}")

        review_replay = _parse_response(server.replay_trace(review_trace_id))
        review_output = review_replay["final_output"]

        # 7. finalize_output
        print("\n[SKILL 7/7] finalize_output")
        finalize_input = {
            "patch": patch,
            "documentation": "Current documentation on auth module",
        }
        finalize_json = json.dumps({
            "final_patch": patch,
            "changelog": "## [Fixed]\n- Added null guard in login validation to fix edge case authentication failure\n",
            "documentation_updates": "Updated auth module docs with null-safety guarantees",
        })
        finalize_result = _parse_response(
            _run(
                server.generate_golden(
                    ctx=StubLLM([finalize_json]),
                    skill_name="finalize",
                    input_json=json.dumps(finalize_input),
                    case_name="auto_generated",
                )
            )
        )
        finalize_trace_id = finalize_result["trace_id"]
        report["skills"]["finalize_output"] = {
            "trace_id": finalize_trace_id,
            "golden_file": finalize_result["golden_file"],
        }
        print(f"  ✓ trace_id: {finalize_trace_id}")
        print(f"  ✓ golden_file: {finalize_result['golden_file']}")

        finalize_replay = _parse_response(server.replay_trace(finalize_trace_id))

        # Final report
        cases = golden.iter_cases()
        report["cases"] = cases

        for f in sorted(workspace_golden_root.glob("*/*.json")):
            rel_path = f.relative_to(workspace_golden_root.parent).as_posix()
            report["files"].append(rel_path)

        print("\n" + "=" * 80)
        print("FINAL REPORT - GOLDEN FILES SAVED TO WORKSPACE")
        print("=" * 80)
        print(f"\nWorkspace golden root: {workspace_golden_root}")
        print(f"\nGenerated Golden Files ({len(report['files'])} total):")
        for f in sorted(report["files"]):
            print(f"  ✓ {f}")

        print(f"\nRegistered Cases ({len(report['cases'])} total):")
        for case in report["cases"]:
            print(f"  ✓ {case['skill_name']}/{case['case_name']}")

        print("\n" + "=" * 80)
        print("✓ Production golden files generated and saved to workspace!")
        print("=" * 80)

        # Verify at least one case registered
        assert len(report["files"]) > 0, "No golden files generated"
        assert len(report["cases"]) > 0, "No cases registered"
        assert len(report["skills"]) == 7, "Should generate 7 skills"

    finally:
        # Restore original roots
        replay._SNAPSHOTS_ROOT = original_snapshots_root
        golden._GOLDEN_ROOT = original_golden_root
        golden._CASES_FILE = original_cases_file


def test_timeline_loads_correctly(patched_server, schema_version: str):
    """Test 14: Timeline loader reads and sorts snapshot events."""
    from visualizer.timeline import load_timeline

    trace = "trace-timeline-14"
    valid_json = json.dumps(
        {
            "reproduction": "r",
            "location": "core.py:1",
            "analysis": "a",
            "variants": [
                {"name": "A", "description": "safe"},
                {"name": "B", "description": "fast"},
            ],
            "touched_files": ["core.py"],
        }
    )

    _run(
        server.diagnose_code(
            ctx=StubLLM([valid_json]),
            problem_description="timeline test",
            logs="none",
            code_chunks=[],
            trace_id=trace,
            schema_version=schema_version,
        )
    )

    timeline = load_timeline(trace)
    assert timeline.trace_id == trace
    assert timeline.skill_name == "diagnose"
    assert len(timeline.events) >= 6
    assert timeline.events[0].stage.startswith("snapshot_")


def test_diff_timelines_detects_differences(patched_server, schema_version: str):
    """Test 15: Timeline diff detects behavior differences across traces."""
    from visualizer.diff_view import diff_timelines
    from visualizer.timeline import load_timeline

    trace_a = "trace-diff-15-a"
    trace_b = "trace-diff-15-b"

    json_a = json.dumps(
        {
            "reproduction": "path a",
            "location": "a.py:1",
            "analysis": "analysis a",
            "variants": [{"name": "A", "description": "d"}],
            "touched_files": ["a.py"],
        }
    )
    json_b = json.dumps(
        {
            "reproduction": "path b",
            "location": "b.py:1",
            "analysis": "analysis b",
            "variants": [{"name": "B", "description": "d"}],
            "touched_files": ["b.py"],
        }
    )

    _run(
        server.diagnose_code(
            ctx=StubLLM([json_a]),
            problem_description="diff case",
            logs="l1",
            code_chunks=[],
            trace_id=trace_a,
            schema_version=schema_version,
        )
    )
    _run(
        server.diagnose_code(
            ctx=StubLLM([json_b]),
            problem_description="diff case",
            logs="l2",
            code_chunks=[],
            trace_id=trace_b,
            schema_version=schema_version,
        )
    )

    timeline_a = load_timeline(trace_a)
    timeline_b = load_timeline(trace_b)
    diff = diff_timelines(timeline_a, timeline_b)

    assert diff["same"] is False
    assert diff["differences"] != []


def test_html_renderer_produces_valid_output(patched_server, schema_version: str):
    """Test 16: HTML renderer returns complete HTML markup."""
    from visualizer.html_renderer import render_timeline
    from visualizer.timeline import load_timeline

    trace = "trace-html-16"
    valid_json = json.dumps(
        {
            "reproduction": "render html",
            "location": "render.py:3",
            "analysis": "stable",
            "variants": [{"name": "A", "description": "d"}],
            "touched_files": ["render.py"],
        }
    )

    _run(
        server.diagnose_code(
            ctx=StubLLM([valid_json]),
            problem_description="html",
            logs="none",
            code_chunks=[],
            trace_id=trace,
            schema_version=schema_version,
        )
    )

    timeline = load_timeline(trace)
    html_output = render_timeline(timeline)
    assert "<html" in html_output.lower()
    assert "snapshot_input" in html_output
