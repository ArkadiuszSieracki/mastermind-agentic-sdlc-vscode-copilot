from __future__ import annotations

from pathlib import Path
import sys

from fastapi import APIRouter, HTTPException

from models.diff import DiffItemModel, DiffModel


router = APIRouter(prefix="/diff", tags=["diff"])


def _ensure_runtime_imports() -> None:
    repo_root = Path(__file__).resolve().parents[2]
    runtime_root = repo_root / "mastermind-mcp"
    if str(runtime_root) not in sys.path:
        sys.path.insert(0, str(runtime_root))
    if str(runtime_root / "src") not in sys.path:
        sys.path.insert(0, str(runtime_root / "src"))


@router.get("/{trace_id_a}/{trace_id_b}", response_model=DiffModel)
def get_diff(trace_id_a: str, trace_id_b: str) -> DiffModel:
    _ensure_runtime_imports()
    try:
        from visualizer.diff_view import diff_timelines
        from visualizer.timeline import load_timeline

        t1 = load_timeline(trace_id_a)
        t2 = load_timeline(trace_id_b)
        diff = diff_timelines(t1, t2)
    except ValueError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except Exception as exc:  # noqa: BLE001
        raise HTTPException(status_code=500, detail=str(exc)) from exc

    return DiffModel(
        same=bool(diff.get("same", False)),
        differences=[
            DiffItemModel(
                stage=str(item.get("stage", "unknown")),
                field=str(item.get("field", "unknown")),
                a=item.get("a"),
                b=item.get("b"),
            )
            for item in diff.get("differences", [])
        ],
    )
