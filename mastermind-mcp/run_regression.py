from __future__ import annotations

import argparse
import asyncio
import sys
import uuid
from types import SimpleNamespace
from typing import Any

from mastermind_mcp import server
from mastermind_mcp.golden import canonical_final_output, diff_outputs, iter_cases, load_golden_output
from mastermind_mcp.replay import replay_trace as replay_trace_impl


class ScriptedContext:
    def __init__(self, scripted_responses: list[str]) -> None:
        self._scripted = list(scripted_responses)

    async def sample(self, user_prompt: str, system_prompt: str, max_tokens: int = 4096):
        if not self._scripted:
            raise RuntimeError("No scripted responses available for this case")
        text = self._scripted.pop(0)
        return SimpleNamespace(text=text)


async def _run_case(case: dict[str, Any]) -> tuple[bool, list[dict[str, Any]]]:
    skill_name = str(case["skill_name"])
    case_name = str(case["case_name"])
    input_payload = dict(case.get("input_json", {}))

    trace_id = f"regression-{skill_name}-{case_name}-{uuid.uuid4()}"
    input_payload["trace_id"] = trace_id
    input_payload.setdefault("schema_version", server.SCHEMA_VERSION)

    scripted_responses = case.get("scripted_responses", [])
    ctx = ScriptedContext(scripted_responses) if server._skill_requires_ctx(skill_name) else None

    await server._execute_skill_by_name(ctx, skill_name, input_payload)

    replay_payload = replay_trace_impl(trace_id)
    actual_output = canonical_final_output(replay_payload["final_output"])
    expected_output = load_golden_output(skill_name, case_name)

    differences = diff_outputs(expected_output, actual_output)
    return len(differences) == 0, differences


async def _run_all(selected_skill: str | None = None) -> int:
    cases = iter_cases()
    if selected_skill:
        cases = [c for c in cases if str(c.get("skill_name")) == selected_skill]

    if not cases:
        print("No registered golden cases found.")
        return 0

    failures = 0
    for case in cases:
        skill_name = str(case["skill_name"])
        case_name = str(case["case_name"])
        label = f"{skill_name}/{case_name}"
        try:
            match, differences = await _run_case(case)
        except Exception as exc:  # noqa: BLE001
            failures += 1
            print(f"[FAIL] {label}")
            print(f"  - differences: [{str(exc)}]")
            continue

        if match:
            print(f"[OK] {label}")
        else:
            failures += 1
            print(f"[FAIL] {label}")
            print(f"  - differences: {differences}")

    return 1 if failures else 0


def main() -> None:
    parser = argparse.ArgumentParser(description="Run golden-file regression checks")
    parser.add_argument("--skill", dest="skill", default=None, help="Run only one skill")
    args = parser.parse_args()

    exit_code = asyncio.run(_run_all(selected_skill=args.skill))
    sys.exit(exit_code)


if __name__ == "__main__":
    main()
