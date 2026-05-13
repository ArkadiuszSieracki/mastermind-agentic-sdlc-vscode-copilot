"""Golden-file helpers for deterministic replay-based regression testing."""

from __future__ import annotations

import json
import os
from pathlib import Path
from typing import Any

_GOLDEN_ROOT = (
    Path(os.environ["GOLDEN_DIR"])
    if os.environ.get("GOLDEN_DIR")
    else Path(__file__).parent.parent.parent.parent / "golden"
)
_CASES_FILE = _GOLDEN_ROOT / "cases.json"


def golden_file_path(skill_name: str, case_name: str) -> Path:
    return _GOLDEN_ROOT / skill_name / f"{case_name}.json"


def save_golden_output(skill_name: str, case_name: str, final_output: dict[str, Any]) -> Path:
    out_file = golden_file_path(skill_name, case_name)
    out_file.parent.mkdir(parents=True, exist_ok=True)
    out_file.write_text(json.dumps(final_output, indent=2, ensure_ascii=False), encoding="utf-8")
    return out_file


def load_golden_output(skill_name: str, case_name: str) -> dict[str, Any]:
    in_file = golden_file_path(skill_name, case_name)
    if not in_file.exists():
        raise ValueError(f"Golden file not found: {in_file}")
    return json.loads(in_file.read_text(encoding="utf-8"))


def extract_sampling_responses(timeline: list[dict[str, Any]]) -> list[str]:
    sampling_events = [
        event
        for event in timeline
        if event.get("stage") == "snapshot_sampling" and isinstance(event.get("raw_llm_response"), str)
    ]
    sampling_events.sort(
        key=lambda x: (
            float(x.get("timestamp", 0.0)),
            int(x.get("sampling_attempt", 0)),
        )
    )
    return [str(event["raw_llm_response"]) for event in sampling_events]


def _load_cases() -> dict[str, dict[str, dict[str, Any]]]:
    if not _CASES_FILE.exists():
        return {}
    raw = json.loads(_CASES_FILE.read_text(encoding="utf-8"))
    if not isinstance(raw, dict):
        return {}
    return raw


def _save_cases(cases: dict[str, dict[str, dict[str, Any]]]) -> None:
    _GOLDEN_ROOT.mkdir(parents=True, exist_ok=True)
    _CASES_FILE.write_text(json.dumps(cases, indent=2, ensure_ascii=False), encoding="utf-8")


def register_case(
    skill_name: str,
    case_name: str,
    input_payload: dict[str, Any],
    scripted_responses: list[str] | None = None,
) -> None:
    cases = _load_cases()
    per_skill = cases.setdefault(skill_name, {})
    per_skill[case_name] = {
        "input_json": input_payload,
        "scripted_responses": list(scripted_responses or []),
    }
    _save_cases(cases)


def load_case(skill_name: str, case_name: str) -> dict[str, Any]:
    cases = _load_cases()
    per_skill = cases.get(skill_name, {})
    case = per_skill.get(case_name)
    if not isinstance(case, dict):
        raise ValueError(f"Case not registered: {skill_name}/{case_name}")
    return case


def iter_cases() -> list[dict[str, Any]]:
    cases = _load_cases()
    out: list[dict[str, Any]] = []
    for skill_name in sorted(cases.keys()):
        per_skill = cases.get(skill_name, {})
        if not isinstance(per_skill, dict):
            continue
        for case_name in sorted(per_skill.keys()):
            case = per_skill.get(case_name)
            if isinstance(case, dict):
                out.append(
                    {
                        "skill_name": skill_name,
                        "case_name": case_name,
                        "input_json": case.get("input_json", {}),
                        "scripted_responses": case.get("scripted_responses", []),
                    }
                )
    return out


def diff_outputs(expected: Any, actual: Any, path: str = "$") -> list[dict[str, Any]]:
    differences: list[dict[str, Any]] = []

    if type(expected) is not type(actual):
        differences.append({"path": path, "expected": expected, "actual": actual})
        return differences

    if isinstance(expected, dict):
        keys = sorted(set(expected.keys()) | set(actual.keys()))
        for key in keys:
            child_path = f"{path}.{key}"
            if key not in expected:
                differences.append({"path": child_path, "expected": None, "actual": actual[key]})
                continue
            if key not in actual:
                differences.append({"path": child_path, "expected": expected[key], "actual": None})
                continue
            differences.extend(diff_outputs(expected[key], actual[key], child_path))
        return differences

    if isinstance(expected, list):
        if len(expected) != len(actual):
            differences.append(
                {
                    "path": path,
                    "expected": expected,
                    "actual": actual,
                    "reason": "list_length_mismatch",
                }
            )
            return differences
        for idx, (left, right) in enumerate(zip(expected, actual)):
            differences.extend(diff_outputs(left, right, f"{path}[{idx}]"))
        return differences

    if expected != actual:
        differences.append({"path": path, "expected": expected, "actual": actual})
    return differences


def canonical_final_output(payload: Any) -> Any:
    if isinstance(payload, dict):
        return {k: v for k, v in payload.items() if k not in {"trace_id", "schema_version"}}
    return payload
