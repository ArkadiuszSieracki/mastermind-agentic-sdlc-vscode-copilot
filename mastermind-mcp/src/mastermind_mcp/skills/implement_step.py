"""Skill: implement_step — implement a single plan step and produce a patch."""

from __future__ import annotations

from mastermind_mcp.schemas import Patch, PlanStep, PreflightResult


SYSTEM_PROMPT = """\
You are a senior engineer implementing exactly ONE step of a plan.
Do NOT implement other steps. Respect all rules.
Return valid JSON only.
Schema:
{
  "patch": "<unified diff>",
  "explanation": "<what was changed and why>"
}
"""


def build_user_message(
    step: PlanStep,
    code_chunks: list[str],
    rules: PreflightResult,
) -> str:
    chunks_block = "\n\n".join(
        f"--- chunk {i + 1} ---\n{chunk}" for i, chunk in enumerate(code_chunks)
    )
    return (
        f"## Step to implement\n{step.model_dump_json(indent=2)}\n\n"
        f"## Rules\n{rules.model_dump_json(indent=2)}\n\n"
        f"## Relevant code\n{chunks_block}"
    )


def parse_response(raw: dict) -> Patch:
    return Patch(patch=raw["patch"], explanation=raw["explanation"])
