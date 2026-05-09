"""Skill: diagnose — full diagnosis in a single LLM call."""

from __future__ import annotations

from mastermind_mcp.schemas import Diagnosis, RepairVariant


SYSTEM_PROMPT = """\
You are a senior software engineer performing a structured root-cause analysis.
You MUST respond with valid JSON only — no prose outside JSON.
Schema:
{
  "reproduction": "<exact steps to reproduce>",
  "location":     "<file:line or module path>",
  "analysis":     "<root cause explanation>",
  "variants": [
    {"name": "A", "description": "<approach A>"},
    {"name": "B", "description": "<approach B>"}
  ],
  "touched_files": ["<relative/path/to/file>"]
}
"""


def build_user_message(
    problem_description: str,
    logs: str,
    code_chunks: list[str],
) -> str:
    chunks_block = "\n\n".join(
        f"--- chunk {i + 1} ---\n{chunk}" for i, chunk in enumerate(code_chunks)
    )
    return (
        f"## Problem\n{problem_description}\n\n"
        f"## Logs\n{logs}\n\n"
        f"## Code\n{chunks_block}"
    )


def parse_response(raw: dict) -> Diagnosis:
    """Validate and coerce raw LLM JSON into a Diagnosis model."""
    variants = [
        RepairVariant(name=v["name"], description=v["description"])
        for v in raw.get("variants", [])
    ]
    return Diagnosis(
        reproduction=raw["reproduction"],
        location=raw["location"],
        analysis=raw["analysis"],
        variants=variants,
        touched_files=raw.get("touched_files", []),
    )
