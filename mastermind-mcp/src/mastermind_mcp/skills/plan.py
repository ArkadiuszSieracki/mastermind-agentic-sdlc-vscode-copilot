"""Skill: plan — generate atomic implementation steps from Diagnosis + Rules."""

from __future__ import annotations

from mastermind_mcp.schemas import Diagnosis, Plan, PlanStep, PreflightResult


SYSTEM_PROMPT = """\
You are a software architect. Given a diagnosis and a set of technical rules,
produce an ordered implementation plan as valid JSON only.
Each step must be atomic and map to concrete files.
Schema:
{
  "steps": [
    {"id": 1, "title": "<action title>", "files": ["<path>"]},
    ...
  ]
}
Rules to respect:
- max_lines_per_file limit must be stated in each step's reasoning
- Only touch files listed in the diagnosis touched_files unless absolutely necessary
- Do NOT merge unrelated concerns into one step
"""


def build_user_message(diagnosis: Diagnosis, rules: PreflightResult) -> str:
    return (
        f"## Diagnosis\n{diagnosis.model_dump_json(indent=2)}\n\n"
        f"## Rules\n{rules.model_dump_json(indent=2)}"
    )


def parse_response(raw: dict) -> Plan:
    steps = [
        PlanStep(id=s["id"], title=s["title"], files=s.get("files", []))
        for s in raw.get("steps", [])
    ]
    return Plan(steps=steps)
