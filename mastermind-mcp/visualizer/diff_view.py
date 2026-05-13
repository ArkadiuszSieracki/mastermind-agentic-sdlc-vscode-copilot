from __future__ import annotations

import json
from typing import Any

from .timeline import Timeline


def diff_timelines(t1: Timeline, t2: Timeline) -> dict[str, Any]:
    """Compare two timelines over replay-relevant fields."""
    fields = [
        ("system_prompt", "system_prompt"),
        ("user_prompt", "user_prompt"),
        ("rag_context", "rag_context"),
        ("behaviorist_overrides", "behaviorist_overrides"),
        ("raw_llm_response", "raw_llm_response"),
        ("parse_result", "parsed_json"),
        ("final_structured_json", "final_output"),
        ("output_payload", "final_output"),
    ]

    view_a = _extract_fields(t1)
    view_b = _extract_fields(t2)

    differences: list[dict[str, Any]] = []
    seen: set[str] = set()
    for source_field, normalized_field in fields:
        if normalized_field in seen:
            continue
        seen.add(normalized_field)

        a_entry = view_a.get(normalized_field)
        b_entry = view_b.get(normalized_field)

        a_val = a_entry["value"] if a_entry else None
        b_val = b_entry["value"] if b_entry else None
        if _normalize(a_val) != _normalize(b_val):
            differences.append(
                {
                    "stage": (a_entry or b_entry or {}).get("stage", "unknown"),
                    "field": normalized_field,
                    "a": a_val,
                    "b": b_val,
                }
            )

    return {
        "same": len(differences) == 0,
        "differences": differences,
    }


def _extract_fields(timeline: Timeline) -> dict[str, dict[str, Any]]:
    out: dict[str, dict[str, Any]] = {}
    for event in timeline.events:
        data = event.data
        if "system_prompt" in data:
            out["system_prompt"] = {"value": data["system_prompt"], "stage": event.stage}
        if "user_prompt" in data:
            out["user_prompt"] = {"value": data["user_prompt"], "stage": event.stage}
        if "rag_context" in data:
            out["rag_context"] = {"value": data["rag_context"], "stage": event.stage}
        if "behaviorist_overrides" in data:
            out["behaviorist_overrides"] = {"value": data["behaviorist_overrides"], "stage": event.stage}
        if "raw_llm_response" in data:
            out["raw_llm_response"] = {"value": data["raw_llm_response"], "stage": event.stage}
        if "parse_result" in data:
            out["parsed_json"] = {"value": data["parse_result"], "stage": event.stage}
        if "final_structured_json" in data:
            out["final_output"] = {"value": data["final_structured_json"], "stage": event.stage}
        if event.stage == "snapshot_output" and isinstance(data.get("output_payload"), dict):
            out["final_output"] = {"value": data["output_payload"], "stage": event.stage}

    return out


def _normalize(value: Any) -> str:
    try:
        return json.dumps(value, sort_keys=True, ensure_ascii=False)
    except TypeError:
        return str(value)
