"""Skill: review — validate a patch against preflight rules."""

from __future__ import annotations

import re

from mastermind_mcp.schemas import PreflightResult, ReviewResult


SYSTEM_PROMPT = """\
You are a strict code reviewer. Check the patch ONLY against the provided rules.
Do not suggest style improvements beyond the rules.
Return valid JSON only.
Schema (approved):   {"approved": true,  "issues": []}
Schema (rejected):   {"approved": false, "issues": ["<issue 1>", ...]}
"""


def build_user_message(patch: str, rules: PreflightResult) -> str:
    return (
        f"## Rules\n{rules.model_dump_json(indent=2)}\n\n"
        f"## Patch\n```diff\n{patch}\n```"
    )


def parse_response(raw: dict) -> ReviewResult:
    return ReviewResult(approved=bool(raw["approved"]), issues=raw.get("issues", []))


# ---------------------------------------------------------------------------
# Deterministic pre-checks (run BEFORE calling LLM)
# ---------------------------------------------------------------------------

def deterministic_check(patch: str, rules: PreflightResult) -> list[str]:
    """Fast, regex-based rule checks that do not require an LLM call."""
    issues: list[str] = []
    rule = rules.rules

    for pattern in rule.forbidden_patterns:
        # Escape for regex; look only in added lines (lines starting with +)
        added_lines = [
            line[1:] for line in patch.splitlines() if line.startswith("+") and not line.startswith("+++")
        ]
        added_block = "\n".join(added_lines)
        if re.search(re.escape(pattern), added_block):
            issues.append(f"Forbidden pattern detected in patch: '{pattern}'")

    return issues
