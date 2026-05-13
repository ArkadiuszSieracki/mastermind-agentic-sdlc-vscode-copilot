from __future__ import annotations

from pathlib import Path
import sys

from fastapi import APIRouter, HTTPException

from models.timeline import TimelineEventModel, TimelineModel


router = APIRouter(prefix="/timeline", tags=["timeline"])


def _ensure_runtime_imports() -> None:
    repo_root = Path(__file__).resolve().parents[2]
    runtime_root = repo_root / "mastermind-mcp"
    if str(runtime_root) not in sys.path:
        sys.path.insert(0, str(runtime_root))
    if str(runtime_root / "src") not in sys.path:
        sys.path.insert(0, str(runtime_root / "src"))


@router.get("/{trace_id}", response_model=TimelineModel)
def get_timeline(trace_id: str) -> TimelineModel:
    _ensure_runtime_imports()
    try:
        from visualizer.timeline import load_timeline

        timeline = load_timeline(trace_id)
    except ValueError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except Exception as exc:  # noqa: BLE001
        raise HTTPException(status_code=500, detail=str(exc)) from exc

    return TimelineModel(
        trace_id=timeline.trace_id,
        skill_name=timeline.skill_name,
        events=[
            TimelineEventModel(stage=e.stage, timestamp=e.timestamp, data=e.data)
            for e in timeline.events
        ],
    )
