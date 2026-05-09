"""Pydantic schemas for all Mastermind MCP skill inputs and outputs."""

from __future__ import annotations

from enum import Enum
from typing import Any

from pydantic import BaseModel, Field


# ---------------------------------------------------------------------------
# Shared enums
# ---------------------------------------------------------------------------

class ActionType(str, Enum):
    UI_FIX = "UI_FIX"
    DOMAIN_FIX = "DOMAIN_FIX"
    WORKFLOW_FIX = "WORKFLOW_FIX"
    EVENT_HANDLER_FIX = "EVENT_HANDLER_FIX"
    STATE_MACHINE_FIX = "STATE_MACHINE_FIX"
    FEATURE_ADD = "FEATURE_ADD"
    BUGFIX = "BUGFIX"


# ---------------------------------------------------------------------------
# diagnose
# ---------------------------------------------------------------------------

class RepairVariant(BaseModel):
    name: str
    description: str


class Diagnosis(BaseModel):
    reproduction: str
    location: str
    analysis: str
    variants: list[RepairVariant]
    touched_files: list[str]


# ---------------------------------------------------------------------------
# classify
# ---------------------------------------------------------------------------

class ClassifyResult(BaseModel):
    action_type: ActionType


# ---------------------------------------------------------------------------
# preflight
# ---------------------------------------------------------------------------

class PreflightRules(BaseModel):
    max_lines_per_file: int
    required_tests: list[str]
    forbidden_patterns: list[str]
    naming_rules: list[str]
    boundaries: list[str]
    xml_docs_required: bool
    changelog_required: bool


class PreflightResult(BaseModel):
    rules: PreflightRules


# ---------------------------------------------------------------------------
# plan
# ---------------------------------------------------------------------------

class PlanStep(BaseModel):
    id: int
    title: str
    files: list[str]


class Plan(BaseModel):
    steps: list[PlanStep]


# ---------------------------------------------------------------------------
# implement_step
# ---------------------------------------------------------------------------

class Patch(BaseModel):
    patch: str
    explanation: str


# ---------------------------------------------------------------------------
# review
# ---------------------------------------------------------------------------

class ReviewResult(BaseModel):
    approved: bool
    issues: list[str] = Field(default_factory=list)


# ---------------------------------------------------------------------------
# finalize
# ---------------------------------------------------------------------------

class FinalOutput(BaseModel):
    final_patch: str
    changelog: str
    documentation_updates: str


# ---------------------------------------------------------------------------
# behaviorist
# ---------------------------------------------------------------------------

class BehaviorReport(BaseModel):
    skill_name: str
    pattern_detected: str | None
    anomaly_score: float = Field(ge=0.0, le=1.0)
    recommendations: list[str]
    raw_log: dict[str, Any]
