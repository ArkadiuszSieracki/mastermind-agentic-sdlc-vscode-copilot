"""Deterministic replay engine for trace-based transaction reconstruction."""

from __future__ import annotations

import json
import time
from pathlib import Path
from typing import Any

import os

_SNAPSHOTS_ROOT = (
    Path(os.environ["SNAPSHOT_DIR"])
    if os.environ.get("SNAPSHOT_DIR")
    else Path(__file__).parent.parent.parent.parent / "snapshots"
)


def record_snapshot(trace_id: str, snapshot: dict[str, Any]) -> None:
    """Append a single snapshot event into snapshots/<skill_name>/<trace_id>.jsonl."""
    skill_name = str(snapshot.get("skill_name", "unknown"))
    if not skill_name:
        skill_name = "unknown"

    payload = dict(snapshot)
    payload["trace_id"] = trace_id
    payload.setdefault("timestamp", time.time())

    out_file = _SNAPSHOTS_ROOT / skill_name / f"{trace_id}.jsonl"
    out_file.parent.mkdir(parents=True, exist_ok=True)
    with out_file.open("a", encoding="utf-8") as fh:
        fh.write(json.dumps(payload, ensure_ascii=False) + "\n")


def load_snapshot(trace_id: str) -> list[dict[str, Any]]:
    """Load all snapshot events for a trace id across all skills in chronological order."""
    if not _SNAPSHOTS_ROOT.exists():
        return []

    timeline: list[dict[str, Any]] = []
    for skill_dir in sorted(p for p in _SNAPSHOTS_ROOT.iterdir() if p.is_dir()):
        trace_file = skill_dir / f"{trace_id}.jsonl"
        if not trace_file.exists():
            continue

        for line in trace_file.read_text(encoding="utf-8").splitlines():
            if not line.strip():
                continue
            event = json.loads(line)
            event.setdefault("skill_name", skill_dir.name)
            timeline.append(event)

    timeline.sort(key=lambda x: (float(x.get("timestamp", 0.0)), str(x.get("skill_name", "")), str(x.get("stage", ""))))
    return timeline


def replay_trace(trace_id: str) -> dict[str, Any]:
    """Replay a trace from persisted snapshots without calling LLM, RAG, or Behaviorist."""
    timeline = load_snapshot(trace_id)
    if not timeline:
        raise ValueError(f"No snapshots found for trace_id={trace_id}")

    final_output: dict[str, Any] | None = None
    schema_version = ""
    skills: list[str] = []

    for event in timeline:
        schema_version = str(event.get("schema_version", schema_version))
        skill_name = str(event.get("skill_name", ""))
        if skill_name and skill_name not in skills:
            skills.append(skill_name)

        if "final_structured_json" in event and isinstance(event["final_structured_json"], dict):
            final_output = event["final_structured_json"]
        elif event.get("stage") == "snapshot_output" and isinstance(event.get("output_payload"), dict):
            final_output = event["output_payload"]

    if final_output is None:
        raise ValueError(f"Trace {trace_id} has no final structured output snapshot")

    return {
        "trace_id": trace_id,
        "schema_version": schema_version,
        "final_output": final_output,
        "timeline": timeline,
        "snapshot_metadata": {
            "event_count": len(timeline),
            "skills": skills,
            "first_timestamp": timeline[0].get("timestamp"),
            "last_timestamp": timeline[-1].get("timestamp"),
        },
    }


def diff_traces(trace_id_a: str, trace_id_b: str) -> dict[str, Any]:
    """Compare deterministic replay-relevant fields between two traces."""
    timeline_a = load_snapshot(trace_id_a)
    timeline_b = load_snapshot(trace_id_b)

    if not timeline_a:
        raise ValueError(f"No snapshots found for trace_id={trace_id_a}")
    if not timeline_b:
        raise ValueError(f"No snapshots found for trace_id={trace_id_b}")

    fields = [
        "system_prompt",
        "user_prompt",
        "rag_context",
        "behaviorist_overrides",
        "raw_llm_response",
        "parsed_json",
        "final_output",
    ]

    value_a = _extract_comparable_fields(timeline_a)
    value_b = _extract_comparable_fields(timeline_b)

    differences: list[dict[str, Any]] = []
    for field in fields:
        a_val = value_a.get(field)
        b_val = value_b.get(field)
        if _normalize_for_compare(a_val) != _normalize_for_compare(b_val):
            differences.append({"field": field, "a": a_val, "b": b_val})

    return {
        "same": len(differences) == 0,
        "differences": differences,
    }


def _extract_comparable_fields(timeline: list[dict[str, Any]]) -> dict[str, Any]:
    out: dict[str, Any] = {
        "system_prompt": None,
        "user_prompt": None,
        "rag_context": None,
        "behaviorist_overrides": None,
        "raw_llm_response": None,
        "parsed_json": None,
        "final_output": None,
    }

    for event in timeline:
        if "system_prompt" in event:
            out["system_prompt"] = event["system_prompt"]
        if "user_prompt" in event:
            out["user_prompt"] = event["user_prompt"]
        if "rag_context" in event:
            out["rag_context"] = event["rag_context"]
        if "behaviorist_overrides" in event:
            out["behaviorist_overrides"] = event["behaviorist_overrides"]
        if "raw_llm_response" in event:
            out["raw_llm_response"] = event["raw_llm_response"]
        if "parse_result" in event:
            out["parsed_json"] = event["parse_result"]
        if "final_structured_json" in event:
            out["final_output"] = event["final_structured_json"]
        if event.get("stage") == "snapshot_output" and isinstance(event.get("output_payload"), dict):
            out["final_output"] = event["output_payload"]

    return out


def _normalize_for_compare(value: Any) -> str:
    try:
        return json.dumps(value, sort_keys=True, ensure_ascii=False)
    except TypeError:
        return str(value)
