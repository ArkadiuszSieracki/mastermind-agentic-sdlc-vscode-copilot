from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from mastermind_mcp import replay


@dataclass
class TimelineEvent:
    stage: str
    timestamp: str
    data: dict[str, Any]


@dataclass
class Timeline:
    trace_id: str
    skill_name: str
    events: list[TimelineEvent]


def load_timeline(trace_id: str) -> Timeline:
    """Load snapshots/<skill>/<trace_id>.jsonl and return sorted timeline."""
    snapshots_root = replay._SNAPSHOTS_ROOT
    if not snapshots_root.exists():
        raise ValueError(f"Snapshots directory not found: {snapshots_root}")

    trace_file, skill_name = _find_trace_file(snapshots_root, trace_id)
    if trace_file is None:
        raise ValueError(f"No snapshots found for trace_id={trace_id}")

    events: list[TimelineEvent] = []
    for line in trace_file.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        payload = json.loads(line)
        stage = str(payload.get("stage", "unknown"))
        timestamp = str(payload.get("timestamp", ""))
        events.append(TimelineEvent(stage=stage, timestamp=timestamp, data=payload))

    events.sort(key=lambda e: (_to_float(e.timestamp), e.stage))
    return Timeline(trace_id=trace_id, skill_name=skill_name, events=events)


def _find_trace_file(snapshots_root: Path, trace_id: str) -> tuple[Path | None, str]:
    for skill_dir in sorted(p for p in snapshots_root.iterdir() if p.is_dir()):
        candidate = skill_dir / f"{trace_id}.jsonl"
        if candidate.exists():
            return candidate, skill_dir.name
    return None, "unknown"


def _to_float(value: str) -> float:
    try:
        return float(value)
    except (TypeError, ValueError):
        return 0.0
