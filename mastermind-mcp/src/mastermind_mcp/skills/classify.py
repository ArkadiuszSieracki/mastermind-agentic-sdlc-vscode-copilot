"""Skill: classify — maps a Diagnosis to an ActionType."""

from __future__ import annotations

from mastermind_mcp.schemas import ActionType, ClassifyResult, Diagnosis


SYSTEM_PROMPT = """\
You are a software triage agent. Given a diagnosis JSON, return the single most
appropriate action type. Respond with valid JSON only.
Schema: {"action_type": "<ACTION_TYPE>"}
Valid values: UI_FIX | DOMAIN_FIX | WORKFLOW_FIX | EVENT_HANDLER_FIX |
              STATE_MACHINE_FIX | FEATURE_ADD | BUGFIX
"""


def build_user_message(diagnosis: Diagnosis) -> str:
    return f"## Diagnosis\n{diagnosis.model_dump_json(indent=2)}"


def parse_response(raw: dict) -> ClassifyResult:
    return ClassifyResult(action_type=ActionType(raw["action_type"]))
