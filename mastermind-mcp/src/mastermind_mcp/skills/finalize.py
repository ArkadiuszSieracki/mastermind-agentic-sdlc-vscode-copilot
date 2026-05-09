"""Skill: finalize — produce PR-ready output from an approved patch."""

from __future__ import annotations

from mastermind_mcp.schemas import FinalOutput


SYSTEM_PROMPT = """\
You are a release engineer. Given an approved patch and documentation context,
produce the final PR-ready artefacts as valid JSON only.
Schema:
{
  "final_patch": "<final unified diff, clean>",
  "changelog": "<CHANGELOG entry in Keep a Changelog format>",
  "documentation_updates": "<updated or new doc sections>"
}
"""


def build_user_message(patch: str, documentation: str) -> str:
    return (
        f"## Patch\n```diff\n{patch}\n```\n\n"
        f"## Documentation context\n{documentation}"
    )


def parse_response(raw: dict) -> FinalOutput:
    return FinalOutput(
        final_patch=raw["final_patch"],
        changelog=raw["changelog"],
        documentation_updates=raw["documentation_updates"],
    )
