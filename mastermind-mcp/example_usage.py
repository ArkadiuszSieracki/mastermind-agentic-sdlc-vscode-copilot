"""
Mastermind 2.0 — minimal example usage
=======================================
Shows the coordinator flow: diagnose → classify → preflight → plan →
(implement_step → review) × steps → finalize

To run with a real LLM, replace _llm_json() in server.py with your
chat-completion call.  This script demonstrates the pipeline with
stubbed responses so you can verify the plumbing end-to-end.
"""

import json
import sys
sys.path.insert(0, "src")

from mastermind_mcp.schemas import ActionType, Diagnosis, Plan, PlanStep, PreflightResult, RepairVariant
from mastermind_mcp.skills import classify, diagnose, finalize, implement_step, plan, preflight, review
from mastermind_mcp.behaviorist import Behaviorist

# ---------------------------------------------------------------------------
# Stub LLM — replace with real model calls in production
# ---------------------------------------------------------------------------

def stub_diagnose() -> dict:
    return {
        "reproduction": "Call activate() on disabled account → 500 error",
        "location": "src/domain/account/AccountService.cs:142",
        "analysis": "Null reference when loading permissions for disabled account",
        "variants": [
            {"name": "A", "description": "Guard clause: return early if account is disabled"},
            {"name": "B", "description": "Lazy-load permissions only when account is active"},
        ],
        "touched_files": ["src/domain/account/AccountService.cs", "tests/AccountServiceTests.cs"],
    }


def stub_classify() -> dict:
    return {"action_type": "DOMAIN_FIX"}


def stub_plan() -> dict:
    return {
        "steps": [
            {"id": 1, "title": "Add guard clause in activate()", "files": ["src/domain/account/AccountService.cs"]},
            {"id": 2, "title": "Add regression test", "files": ["tests/AccountServiceTests.cs"]},
        ]
    }


def stub_implement(step_id: int) -> dict:
    patches = {
        1: {
            "patch": "--- a/src/domain/account/AccountService.cs\n+++ b/src/domain/account/AccountService.cs\n@@ -140,6 +140,10 @@\n+if (!account.IsActive)\n+    return Result.Fail(\"Account is disabled\");\n",
            "explanation": "Guard clause prevents null-ref when account is disabled.",
        },
        2: {
            "patch": "--- a/tests/AccountServiceTests.cs\n+++ b/tests/AccountServiceTests.cs\n@@ -50,0 +51,8 @@\n+[Fact]\n+public async Task Activate_DisabledAccount_ReturnsFailure()\n+{ ... }\n",
            "explanation": "Regression test for the guard clause.",
        },
    }
    return patches.get(step_id, {"patch": "", "explanation": ""})


def stub_review(approved: bool) -> dict:
    return {"approved": approved, "issues": []}


def stub_finalize() -> dict:
    return {
        "final_patch": "<combined clean diff>",
        "changelog": "## [2.0.1] - 2026-05-08\n### Fixed\n- Null-ref in AccountService.activate() for disabled accounts",
        "documentation_updates": "Updated AccountService docs: activate() now returns Result.Fail for disabled accounts.",
    }


# ---------------------------------------------------------------------------
# Pipeline
# ---------------------------------------------------------------------------

def run_pipeline() -> None:
    beh = Behaviorist()

    # 1. diagnose
    print("=== diagnose ===")
    diag_raw = stub_diagnose()
    diag = diagnose.parse_response(diag_raw)
    print(diag.model_dump_json(indent=2))
    beh.analyze("diagnose", {}, diag.model_dump())

    # 2. classify
    print("\n=== classify ===")
    cls_raw = stub_classify()
    cls_result = classify.parse_response(cls_raw)
    print(cls_result.model_dump_json(indent=2))
    beh.analyze("classify", {}, cls_result.model_dump())

    # 3. preflight (deterministic)
    print("\n=== preflight ===")
    pre_result = preflight.compute_rules(cls_result.action_type, diag.touched_files)
    print(pre_result.model_dump_json(indent=2))
    beh.analyze("preflight", {}, pre_result.model_dump())

    # 4. plan
    print("\n=== plan ===")
    plan_raw = stub_plan()
    plan_result = plan.parse_response(plan_raw)
    print(plan_result.model_dump_json(indent=2))
    beh.analyze("plan", {}, plan_result.model_dump())

    # 5-6. implement_step + review for each step
    all_patches: list[str] = []
    for step in plan_result.steps:
        print(f"\n=== implement_step {step.id} ===")
        patch_raw = stub_implement(step.id)
        patch = implement_step.parse_response(patch_raw)
        print(patch.model_dump_json(indent=2))
        beh.analyze("implement_step", {"step_id": step.id}, patch.model_dump())

        print(f"\n=== review step {step.id} ===")
        det_issues = review.deterministic_check(patch.patch, pre_result)
        if det_issues:
            print(f"Deterministic issues: {det_issues}")
            continue
        rev_raw = stub_review(approved=True)
        rev_result = review.parse_response(rev_raw)
        print(rev_result.model_dump_json(indent=2))
        beh.analyze("review", {}, rev_result.model_dump())

        if rev_result.approved:
            all_patches.append(patch.patch)

    # 7. finalize
    print("\n=== finalize ===")
    combined_patch = "\n".join(all_patches)
    fin_raw = stub_finalize()
    fin_result = finalize.parse_response(fin_raw)
    print(fin_result.model_dump_json(indent=2))
    beh.analyze("finalize", {}, fin_result.model_dump())

    print("\n=== behavior logs ===")
    for entry in beh.get_recent_logs(10):
        print(json.dumps(entry, indent=2))


if __name__ == "__main__":
    run_pipeline()
