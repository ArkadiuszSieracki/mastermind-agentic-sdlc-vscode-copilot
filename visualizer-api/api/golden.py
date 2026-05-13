from __future__ import annotations

import json
from pathlib import Path
import sys
from typing import Any

from fastapi import APIRouter, HTTPException


router = APIRouter(prefix="/golden", tags=["golden"])


def _ensure_runtime_imports() -> None:
    repo_root = Path(__file__).resolve().parents[2]
    runtime_root = repo_root / "mastermind-mcp"
    if str(runtime_root) not in sys.path:
        sys.path.insert(0, str(runtime_root))
    if str(runtime_root / "src") not in sys.path:
        sys.path.insert(0, str(runtime_root / "src"))


def _load_cases_file(repo_root: Path) -> tuple[Path, dict[str, Any]]:
    candidates = [
        repo_root / "golden" / "cases.json",
        repo_root / "mastermind-mcp" / "golden" / "cases.json",
    ]
    for candidate in candidates:
        if candidate.exists():
            payload = json.loads(candidate.read_text(encoding="utf-8"))
            if isinstance(payload, dict):
                return candidate, payload
    raise ValueError("golden/cases.json not found")


def _find_trace_id_for_golden(skill_name: str, expected_output: dict[str, Any]) -> str:
    from mastermind_mcp.golden import canonical_final_output
    from mastermind_mcp.replay import _SNAPSHOTS_ROOT, replay_trace

    expected = canonical_final_output(expected_output)
    skill_dir = _SNAPSHOTS_ROOT / skill_name
    if not skill_dir.exists():
        return ""

    for trace_file in sorted(skill_dir.glob("*.jsonl")):
        trace_id = trace_file.stem
        try:
            replayed = replay_trace(trace_id)
        except Exception:  # noqa: BLE001
            continue
        actual = canonical_final_output(replayed.get("final_output", {}))
        if actual == expected:
            return trace_id
    return ""


@router.get("", response_model=list[dict[str, Any]])
def get_golden_cases() -> list[dict[str, Any]]:
    _ensure_runtime_imports()

    try:
        repo_root = Path(__file__).resolve().parents[2]
        cases_file, cases_payload = _load_cases_file(repo_root)

        rows: list[dict[str, Any]] = []
        golden_root = cases_file.parent
        for skill_name in sorted(cases_payload.keys()):
            per_skill = cases_payload.get(skill_name)
            if not isinstance(per_skill, dict):
                continue
            for case_name in sorted(per_skill.keys()):
                case_payload = per_skill.get(case_name)
                if not isinstance(case_payload, dict):
                    continue
                golden_file = golden_root / skill_name / f"{case_name}.json"
                if not golden_file.exists():
                    trace_id = ""
                else:
                    expected_output = json.loads(golden_file.read_text(encoding="utf-8"))
                    trace_id = _find_trace_id_for_golden(skill_name, expected_output)

                rows.append(
                    {
                        "skill": skill_name,
                        "case": case_name,
                        "trace_id": trace_id,
                        "input": case_payload.get("input_json", {}),
                    }
                )

        return rows
    except ValueError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except Exception as exc:  # noqa: BLE001
        raise HTTPException(status_code=500, detail=str(exc)) from exc
