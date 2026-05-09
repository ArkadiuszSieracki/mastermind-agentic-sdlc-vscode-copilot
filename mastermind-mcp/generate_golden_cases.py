"""Auto-generate golden files for all MCP skills with deterministic workflows."""

from __future__ import annotations

import asyncio
import json
import sys
import uuid
from pathlib import Path
from types import SimpleNamespace
from typing import Any

# Setup minimal server/stubs context
from mastermind_mcp import golden, replay, server
from mastermind_mcp.schemas import ActionType
from tests.stub_llm import StubLLM
from tests.stub_rag import StubRAG
from mastermind_mcp.behaviorist import Behaviorist


_DIAGNOSE_RESPONSE = {
    "reproduction": "User cannot login on first attempt with correct credentials",
    "location": "auth/login.py:42",
    "analysis": "Missing null check before credential validation causes exception on edge case",
    "variants": [
        {"name": "A", "description": "Add null guard before validation"},
        {"name": "B", "description": "Validate credentials in separate try-catch"},
    ],
    "touched_files": ["auth/login.py"],
}

_CLASSIFY_RESPONSE = {"action_type": "BUGFIX"}

_PLAN_RESPONSE = {
    "steps": [
        {"id": 1, "title": "Add null guard in login validation", "files": ["auth/login.py"]},
        {"id": 2, "title": "Add regression test for edge case", "files": ["tests/auth_test.py"]},
    ]
}

_IMPLEMENT_STEP_RESPONSE = {
    "patch": "--- a/auth/login.py\n+++ b/auth/login.py\n@@ -40,6 +40,8 @@\n def validate(creds):\n+    if creds is None:\n+        return False\n     return creds.user and creds.pass\n",
    "explanation": "Added null guard before credential validation",
}

_REVIEW_RESPONSE = {"approved": True, "issues": []}

_FINALIZE_RESPONSE = {
    "final_patch": "--- a/auth/login.py\n+++ b/auth/login.py\n@@ -40,6 +40,8 @@\n def validate(creds):\n+    if creds is None:\n+        return False\n     return creds.user and creds.pass\n",
    "changelog": "## [Fixed]\n- Added null guard in login validation to fix edge case authentication failure\n",
    "documentation_updates": "Updated auth module docs with null-safety guarantees",
}


async def generate_all_golden() -> dict[str, Any]:
    """Generate golden files for all 7 skills deterministically."""
    tmp_root = Path("/tmp/mastermind_golden_gen")
    tmp_root.mkdir(exist_ok=True, parents=True)

    import pytest  # noqa
    monkeypatch = pytest.MonkeyPatch()
    rag = StubRAG()
    behaviorist = Behaviorist()

    monkeypatch.setattr(server, "_behaviorist", behaviorist)
    monkeypatch.setattr(server, "_rag", rag)
    monkeypatch.setattr(replay, "_SNAPSHOTS_ROOT", tmp_root / "snapshots")
    monkeypatch.setattr(golden, "_GOLDEN_ROOT", tmp_root / "golden")
    monkeypatch.setattr(golden, "_CASES_FILE", (tmp_root / "golden") / "cases.json")

    report: dict[str, Any] = {}

    try:
        # 1. diagnose_code
        diagnose_input = {
            "problem_description": "Cannot login with valid credentials in production",
            "logs": "ERROR: NullReferenceException at auth.login.py:42",
            "code_chunks": [],
        }
        diagnose_trace = str(uuid.uuid4())
        diagnose_result = await server.generate_golden(
            ctx=StubLLM([json.dumps(_DIAGNOSE_RESPONSE)]),
            skill_name="diagnose_code",
            input_json=json.dumps(diagnose_input),
            case_name="auto_generated",
        )
        diagnose_payload = json.loads(diagnose_result)
        report["diagnose_code"] = {
            "input": diagnose_input,
            "trace_id": diagnose_payload["trace_id"],
            "golden_file": diagnose_payload["golden_file"],
        }

        diagnose_output = json.loads(
            await server.replay_trace(diagnose_payload["trace_id"])
        )
        report["diagnose_code"]["replay_valid"] = (
            diagnose_output["final_output"] is not None
            and "reproduction" in diagnose_output["final_output"]
        )

        # 2. classify_diagnosis
        diagnose_full_json = json.dumps(_DIAGNOSE_RESPONSE | {"trace_id": diagnose_payload["trace_id"], "schema_version": "2.0"})
        classify_input = {"diagnosis_json": diagnose_full_json}
        classify_result = await server.generate_golden(
            ctx=StubLLM([json.dumps(_CLASSIFY_RESPONSE)]),
            skill_name="classify_diagnosis",
            input_json=json.dumps(classify_input),
            case_name="auto_generated",
        )
        classify_payload = json.loads(classify_result)
        report["classify_diagnosis"] = {
            "input_len": len(json.dumps(classify_input)),
            "trace_id": classify_payload["trace_id"],
            "golden_file": classify_payload["golden_file"],
        }

        classify_output = json.loads(
            await server.replay_trace(classify_payload["trace_id"])
        )
        report["classify_diagnosis"]["replay_valid"] = (
            classify_output["final_output"] is not None
            and "action_type" in classify_output["final_output"]
        )

        # 3. preflight_check
        preflight_input = {
            "action_type": "BUGFIX",
            "touched_files": ["auth/login.py", "tests/auth_test.py"],
        }
        preflight_result = await server.generate_golden(
            ctx=None,  # preflight is deterministic, no LLM needed
            skill_name="preflight_check",
            input_json=json.dumps(preflight_input),
            case_name="auto_generated",
        )
        preflight_payload = json.loads(preflight_result)
        report["preflight_check"] = {
            "input": preflight_input,
            "trace_id": preflight_payload["trace_id"],
            "golden_file": preflight_payload["golden_file"],
        }

        preflight_output = json.loads(
            await server.replay_trace(preflight_payload["trace_id"])
        )
        report["preflight_check"]["replay_valid"] = (
            preflight_output["final_output"] is not None
            and "rules" in preflight_output["final_output"]
        )

        # 4. plan_implementation
        plan_input = {
            "diagnosis_json": diagnose_full_json,
            "rules_json": json.dumps(
                preflight_output["final_output"]
                | {"trace_id": preflight_payload["trace_id"], "schema_version": "2.0"}
            ),
        }
        plan_result = await server.generate_golden(
            ctx=StubLLM([json.dumps(_PLAN_RESPONSE)]),
            skill_name="plan_implementation",
            input_json=json.dumps(plan_input),
            case_name="auto_generated",
        )
        plan_payload = json.loads(plan_result)
        report["plan_implementation"] = {
            "input_len": len(json.dumps(plan_input)),
            "trace_id": plan_payload["trace_id"],
            "golden_file": plan_payload["golden_file"],
        }

        plan_output = json.loads(
            await server.replay_trace(plan_payload["trace_id"])
        )
        report["plan_implementation"]["replay_valid"] = (
            plan_output["final_output"] is not None
            and "steps" in plan_output["final_output"]
        )

        # 5. implement_plan_step
        step = _PLAN_RESPONSE["steps"][0]
        step_json = json.dumps(step | {"trace_id": plan_payload["trace_id"], "schema_version": "2.0"})
        rules_json = json.dumps(
            preflight_output["final_output"]
            | {"trace_id": preflight_payload["trace_id"], "schema_version": "2.0"}
        )
        implement_input = {
            "step_json": step_json,
            "rules_json": rules_json,
            "code_chunks": ["def validate(creds):\n    return creds.user and creds.pass"],
        }
        implement_result = await server.generate_golden(
            ctx=StubLLM([json.dumps(_IMPLEMENT_STEP_RESPONSE)]),
            skill_name="implement_plan_step",
            input_json=json.dumps(implement_input),
            case_name="auto_generated",
        )
        implement_payload = json.loads(implement_result)
        report["implement_plan_step"] = {
            "input_len": len(json.dumps(implement_input)),
            "trace_id": implement_payload["trace_id"],
            "golden_file": implement_payload["golden_file"],
        }

        implement_output = json.loads(
            await server.replay_trace(implement_payload["trace_id"])
        )
        report["implement_plan_step"]["replay_valid"] = (
            implement_output["final_output"] is not None
            and "patch" in implement_output["final_output"]
        )

        # 6. review_patch
        patch = _IMPLEMENT_STEP_RESPONSE["patch"]
        review_input = {
            "patch": patch,
            "rules_json": rules_json,
        }
        review_result = await server.generate_golden(
            ctx=StubLLM([json.dumps(_REVIEW_RESPONSE)]),
            skill_name="review_patch",
            input_json=json.dumps(review_input),
            case_name="auto_generated",
        )
        review_payload = json.loads(review_result)
        report["review_patch"] = {
            "input_len": len(json.dumps(review_input)),
            "trace_id": review_payload["trace_id"],
            "golden_file": review_payload["golden_file"],
        }

        review_output = json.loads(
            await server.replay_trace(review_payload["trace_id"])
        )
        report["review_patch"]["replay_valid"] = (
            review_output["final_output"] is not None
            and "approved" in review_output["final_output"]
        )

        # 7. finalize_output
        finalize_input = {
            "patch": patch,
            "documentation": "Current documentation on auth module",
        }
        finalize_result = await server.generate_golden(
            ctx=StubLLM([json.dumps(_FINALIZE_RESPONSE)]),
            skill_name="finalize_output",
            input_json=json.dumps(finalize_input),
            case_name="auto_generated",
        )
        finalize_payload = json.loads(finalize_result)
        report["finalize_output"] = {
            "input_len": len(json.dumps(finalize_input)),
            "trace_id": finalize_payload["trace_id"],
            "golden_file": finalize_payload["golden_file"],
        }

        finalize_output = json.loads(
            await server.replay_trace(finalize_payload["trace_id"])
        )
        report["finalize_output"]["replay_valid"] = (
            finalize_output["final_output"] is not None
            and "final_patch" in finalize_output["final_output"]
        )

        # Verify self-diff for one trace
        self_diff = json.loads(await server.diff_traces(diagnose_payload["trace_id"], diagnose_payload["trace_id"]))
        report["self_diff_validation"] = self_diff["same"]

        # Load final cases.json
        report["golden_cases"] = golden.iter_cases()

        # List generated files
        golden_root = golden._GOLDEN_ROOT
        if golden_root.exists():
            report["golden_files"] = []
            for skill_dir in sorted(golden_root.glob("*/")): 
                for case_file in sorted(skill_dir.glob("*.json")):
                    report["golden_files"].append(case_file.relative_to(golden_root).as_posix())

        return report

    finally:
        monkeypatch.undo()


async def main() -> None:
    report = await generate_all_golden()

    print("\n" + "=" * 80)
    print("GOLDEN FILE AUTO-GENERATION REPORT")
    print("=" * 80)

    for skill_name in [
        "diagnose_code",
        "classify_diagnosis",
        "preflight_check",
        "plan_implementation",
        "implement_plan_step",
        "review_patch",
        "finalize_output",
    ]:
        if skill_name not in report:
            print(f"\n[SKIP] {skill_name} - not generated")
            continue

        skill_report = report[skill_name]
        print(f"\n[OK] {skill_name}")
        print(f"     trace_id: {skill_report.get('trace_id', '?')[:12]}...")
        print(f"     golden_file: {skill_report.get('golden_file', '?')}")
        print(f"     replay_valid: {skill_report.get('replay_valid', '?')}")

    print(f"\nSelf-Diff Validation (trace self-compare): {report.get('self_diff_validation', '?')}")

    print(f"\nGenerated Golden Files ({len(report.get('golden_files', []))} total):")
    for f in report.get("golden_files", []):
        print(f"  ✓ {f}")

    cases = report.get("golden_cases", [])
    print(f"\nRegistered Cases ({len(cases)} total):")
    for case in cases:
        print(f"  ✓ {case['skill_name']}/{case['case_name']}")

    print("\n" + "=" * 80)
    print("All golden files generated successfully!")
    print("=" * 80 + "\n")


if __name__ == "__main__":
    asyncio.run(main())
