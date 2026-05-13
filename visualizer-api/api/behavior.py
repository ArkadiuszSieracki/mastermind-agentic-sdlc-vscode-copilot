from __future__ import annotations

from pathlib import Path
import sys
from typing import Any

from fastapi import APIRouter, HTTPException


router = APIRouter(prefix="/behavior", tags=["behavior"])


def _ensure_runtime_imports() -> None:
    repo_root = Path(__file__).resolve().parents[2]
    runtime_root = repo_root / "mastermind-mcp"
    if str(runtime_root) not in sys.path:
        sys.path.insert(0, str(runtime_root))
    if str(runtime_root / "src") not in sys.path:
        sys.path.insert(0, str(runtime_root / "src"))


def _stage_from_event_type(event_type: str) -> str:
    mapping = {
        "sampling_error": "sampling",
        "parse_error": "parse",
        "validation_error": "validation",
        "override_applied": "observe",
        "success": "output",
    }
    return mapping.get(event_type, "observe")


@router.get("/{trace_id}", response_model=dict[str, Any])
def get_behavior_events(trace_id: str) -> dict[str, Any]:
    _ensure_runtime_imports()

    try:
        from visualizer.timeline import load_timeline

        timeline = load_timeline(trace_id)
    except ValueError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except Exception as exc:  # noqa: BLE001
        raise HTTPException(status_code=500, detail=str(exc)) from exc

    events: list[dict[str, Any]] = []
    for event in timeline.events:
        payload = event.data if isinstance(event.data, dict) else {}
        if str(event.stage) != "snapshot_behavior":
            continue

        event_type = str(payload.get("event_type", "unknown"))
        events.append(
            {
                "stage": _stage_from_event_type(event_type),
                "event_type": event_type,
                "timestamp": event.timestamp,
                "overrides": payload.get("behaviorist_overrides", {}),
            }
        )

    return {"events": events}
