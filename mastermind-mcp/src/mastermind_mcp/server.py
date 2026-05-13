"""Mastermind MCP Server 2.0 - deterministic pipeline entry point."""

from __future__ import annotations

import json
import os
import uuid
from json import JSONDecodeError
from pathlib import Path
from typing import Annotated, Any, Callable

from mcp.server.fastmcp import Context, FastMCP
from pydantic import Field

from mastermind_mcp.behaviorist import Behaviorist
from mastermind_mcp.golden import (
    canonical_final_output,
    diff_outputs,
    extract_sampling_responses,
    load_golden_output,
    register_case,
    save_golden_output,
)
from mastermind_mcp.rag import ChunkingConfig, RAGProvider
from mastermind_mcp.replay import (
    diff_traces as diff_traces_impl,
    record_snapshot,
    replay_trace as replay_trace_impl,
)
from mastermind_mcp.schemas import (
    ActionType,
    Diagnosis,
    Plan,
    PlanStep,
    PreflightResult,
    RepairVariant,
)
from mastermind_mcp.skills import (
    classify,
    diagnose,
    finalize,
    implement_step,
    plan,
    preflight,
    review,
)

SCHEMA_VERSION = "2.0"

MCP_HOST = os.environ.get("MCP_HOST", "127.0.0.1")
MCP_PORT = int(os.environ.get("MCP_PORT", "8000"))
MCP_STREAMABLE_HTTP_PATH = os.environ.get("MCP_STREAMABLE_HTTP_PATH", "/mcp")

mcp = FastMCP(
    "mastermind-mcp",
    host=MCP_HOST,
    port=MCP_PORT,
    streamable_http_path=MCP_STREAMABLE_HTTP_PATH,
    instructions=(
        "Mastermind 2.0 deterministic SDLC pipeline with RAG and Behaviorist.\n"
        "Order: diagnose_code -> classify_diagnosis -> preflight_check -> plan_implementation\n"
        "-> (implement_plan_step -> review_patch) x N -> finalize_output.\n"
        "RAG retrieval is done in MCP; host LLM is called through ctx.sample()."
    ),
)

_behaviorist = Behaviorist()
_rag = RAGProvider()

_SKILL_NAME_ALIASES = {
    "diagnose": "diagnose",
    "diagnose_code": "diagnose",
    "classify": "classify",
    "classify_diagnosis": "classify",
    "preflight": "preflight",
    "preflight_check": "preflight",
    "plan": "plan",
    "plan_implementation": "plan",
    "implement_step": "implement_step",
    "implement_plan_step": "implement_step",
    "review": "review",
    "review_patch": "review",
    "finalize": "finalize",
    "finalize_output": "finalize",
}
_ASYNC_SKILLS = {"diagnose", "classify", "plan", "implement_step", "review", "finalize"}


class SamplingError(Exception):
    pass


class ParseError(Exception):
    pass


def _record_snapshot(
    skill_name: str,
    trace_id: str,
    schema_version: str,
    stage: str,
    **payload: Any,
) -> None:
    snapshot = {
        "skill_name": skill_name,
        "stage": stage,
        "schema_version": schema_version,
        **payload,
    }
    record_snapshot(trace_id, snapshot)


def _ensure_meta(trace_id: str | None, schema_version: str | None) -> tuple[str, str]:
    tid = trace_id or str(uuid.uuid4())
    version = schema_version or SCHEMA_VERSION
    return tid, version


def _success_payload(data: dict, trace_id: str, schema_version: str) -> str:
    payload = {**data, "trace_id": trace_id, "schema_version": schema_version}
    return json.dumps(payload, indent=2, ensure_ascii=False)


def _error_payload(
    skill_name: str,
    event_type: str,
    code: str,
    message: str,
    trace_id: str,
    schema_version: str,
    details: dict | None = None,
) -> str:
    payload = {
        "error": {
            "skill": skill_name,
            "event_type": event_type,
            "code": code,
            "message": message,
            "details": details or {},
        },
        "trace_id": trace_id,
        "schema_version": schema_version,
    }
    return json.dumps(payload, indent=2, ensure_ascii=False)


def _strip_code_fences(text: str) -> str:
    clean = text.strip()
    if clean.startswith("```"):
        clean = clean[3:]
        if clean.startswith("json"):
            clean = clean[4:]
        if clean.endswith("```"):
            clean = clean[:-3]
    return clean.strip()


def _extract_first_json_object(text: str) -> dict:
    decoder = json.JSONDecoder()
    for idx, ch in enumerate(text):
        if ch != "{":
            continue
        try:
            obj, _ = decoder.raw_decode(text[idx:])
            if isinstance(obj, dict):
                return obj
        except JSONDecodeError:
            continue
    raise ParseError("Could not recover JSON object from model response")


def _parse_json_with_recovery(text: str) -> dict:
    cleaned = _strip_code_fences(text)
    try:
        parsed = json.loads(cleaned)
    except JSONDecodeError:
        parsed = _extract_first_json_object(cleaned)

    if not isinstance(parsed, dict):
        raise ParseError("Model response is not a JSON object")
    return parsed


def _parse_json_with_recovery_detailed(text: str) -> tuple[dict, dict[str, Any]]:
    cleaned = _strip_code_fences(text)

    strict_result: dict[str, Any]
    recovery_result: dict[str, Any]

    try:
        strict_value = json.loads(cleaned)
        if not isinstance(strict_value, dict):
            strict_result = {
                "ok": False,
                "error": "Model response is not a JSON object",
            }
        else:
            strict_result = {
                "ok": True,
                "value": strict_value,
            }
    except JSONDecodeError as exc:
        strict_result = {"ok": False, "error": str(exc)}

    if strict_result.get("ok"):
        return strict_result["value"], {
            "strict_parse": strict_result,
            "recovery_parse": {"ok": False, "skipped": True},
        }

    try:
        recovered = _extract_first_json_object(cleaned)
        recovery_result = {
            "ok": True,
            "value": recovered,
        }
        return recovered, {
            "strict_parse": strict_result,
            "recovery_parse": recovery_result,
        }
    except ParseError as exc:
        recovery_result = {
            "ok": False,
            "error": str(exc),
        }
        raise ParseError(str(exc)) from exc


async def _sample_text(ctx: Context, system_prompt: str, user_prompt: str) -> str:
    try:
        result = await ctx.sample(user_prompt, system_prompt=system_prompt, max_tokens=4096)
    except Exception as exc:  # noqa: BLE001
        raise SamplingError(str(exc)) from exc
    return result.text


async def _sample_json_with_policy(
    ctx: Context,
    system_prompt: str,
    user_prompt: str,
    on_parse_error: Callable[[str], None] | None = None,
    on_sampling: Callable[[str, int], None] | None = None,
    on_parse_result: Callable[[dict[str, Any], int], None] | None = None,
) -> dict:
    """
    Retry policy:
    - sampling retry = 0
    - parse retry = 1 (one extra sampling call)
    - logic retry = 0
    """
    first_text = await _sample_text(ctx, system_prompt, user_prompt)
    if on_sampling:
        on_sampling(first_text, 1)
    try:
        parsed, parse_info = _parse_json_with_recovery_detailed(first_text)
        if on_parse_result:
            on_parse_result(parse_info, 1)
        return parsed
    except ParseError as exc:
        if on_parse_result:
            on_parse_result(
                {
                    "strict_parse": {"ok": False},
                    "recovery_parse": {"ok": False, "error": str(exc)},
                },
                1,
            )
        if on_parse_error:
            on_parse_error(str(exc))
        second_text = await _sample_text(ctx, system_prompt, user_prompt)
        if on_sampling:
            on_sampling(second_text, 2)
        parsed, parse_info = _parse_json_with_recovery_detailed(second_text)
        if on_parse_result:
            on_parse_result(parse_info, 2)
        return parsed


def _rag_context(
    topic: str,
    filters: dict[str, Any] | None = None,
    k: int = 5,
    chunking: ChunkingConfig | None = None,
) -> tuple[str, list[dict[str, Any]]]:
    if hasattr(_rag, "query_with_snapshot"):
        return _rag.query_with_snapshot(topic, filters, k, chunking=chunking)

    chunks = _rag.query(topic, filters, k, chunking=chunking)
    if not chunks:
        return "", []
    context = "\n\n".join(c.to_context_block() for c in chunks)
    serialized = [{"topic": c.topic, "content": c.content, "metadata": c.metadata} for c in chunks]
    return context, serialized


def _append_rag_context(user_message: str, *context_blocks: str) -> str:
    blocks = [b for b in context_blocks if b and b.strip()]
    if not blocks:
        return user_message
    return user_message + "\n\n## Retrieved Context\n" + "\n\n".join(blocks)


def _diagnosis_from_json(payload: dict) -> Diagnosis:
    return Diagnosis(
        reproduction=payload["reproduction"],
        location=payload["location"],
        analysis=payload["analysis"],
        variants=[RepairVariant(**v) for v in payload["variants"]],
        touched_files=payload.get("touched_files", []),
    )


def _strip_meta(payload: dict) -> dict:
    return {k: v for k, v in payload.items() if k not in {"trace_id", "schema_version"}}


def _apply_preflight_whitelist(base_rules: PreflightResult, patches: dict) -> PreflightResult:
    from mastermind_mcp.schemas import PreflightRules

    merged = dict(base_rules.rules.model_dump())

    if "max_lines_per_file" in patches:
        merged["max_lines_per_file"] = int(patches["max_lines_per_file"])

    if bool(patches.get("allow_missing_xml_docs", False)):
        merged["xml_docs_required"] = False

    if bool(patches.get("allow_large_diff", False)):
        merged["max_lines_per_file"] = max(int(merged.get("max_lines_per_file", 200)), 400)

    return PreflightResult(rules=PreflightRules(**merged))


def _observe_error(
    skill_name: str,
    event_type: str,
    input_payload: dict,
    message: str,
) -> None:
    _behaviorist.observe(
        skill_name,
        input_payload,
        {"error": message},
        event_type=event_type,
    )


def _normalize_skill_name(skill_name: str) -> str:
    normalized = _SKILL_NAME_ALIASES.get(skill_name, skill_name)
    if normalized not in {"diagnose", "classify", "preflight", "plan", "implement_step", "review", "finalize"}:
        raise ValueError(f"Unsupported skill_name={skill_name}")
    return normalized


def _skill_requires_ctx(skill_name: str) -> bool:
    return skill_name in _ASYNC_SKILLS


def _sanitize_case_input(input_payload: dict[str, Any]) -> dict[str, Any]:
    return {k: v for k, v in input_payload.items() if k not in {"trace_id", "schema_version"}}


async def _execute_skill_by_name(ctx: Context | None, skill_name: str, input_payload: dict[str, Any]) -> str:
    canonical = _normalize_skill_name(skill_name)

    if _skill_requires_ctx(canonical) and ctx is None:
        raise ValueError(f"Skill {canonical} requires ctx for sampling")

    if canonical == "diagnose":
        return await diagnose_code(
            ctx=ctx,
            problem_description=str(input_payload["problem_description"]),
            logs=str(input_payload["logs"]),
            code_chunks=list(input_payload.get("code_chunks", [])),
            trace_id=str(input_payload.get("trace_id", "")),
            schema_version=str(input_payload.get("schema_version", SCHEMA_VERSION)),
        )

    if canonical == "classify":
        return await classify_diagnosis(
            ctx=ctx,
            diagnosis_json=str(input_payload["diagnosis_json"]),
            trace_id=str(input_payload.get("trace_id", "")),
            schema_version=str(input_payload.get("schema_version", SCHEMA_VERSION)),
        )

    if canonical == "preflight":
        return preflight_check(
            action_type=str(input_payload["action_type"]),
            touched_files=list(input_payload.get("touched_files", [])),
            trace_id=str(input_payload.get("trace_id", "")),
            schema_version=str(input_payload.get("schema_version", SCHEMA_VERSION)),
        )

    if canonical == "plan":
        return await plan_implementation(
            ctx=ctx,
            diagnosis_json=str(input_payload["diagnosis_json"]),
            rules_json=str(input_payload["rules_json"]),
            trace_id=str(input_payload.get("trace_id", "")),
            schema_version=str(input_payload.get("schema_version", SCHEMA_VERSION)),
        )

    if canonical == "implement_step":
        return await implement_plan_step(
            ctx=ctx,
            step_json=str(input_payload["step_json"]),
            rules_json=str(input_payload["rules_json"]),
            code_chunks=list(input_payload.get("code_chunks", [])),
            trace_id=str(input_payload.get("trace_id", "")),
            schema_version=str(input_payload.get("schema_version", SCHEMA_VERSION)),
        )

    if canonical == "review":
        return await review_patch(
            ctx=ctx,
            patch=str(input_payload["patch"]),
            rules_json=str(input_payload["rules_json"]),
            trace_id=str(input_payload.get("trace_id", "")),
            schema_version=str(input_payload.get("schema_version", SCHEMA_VERSION)),
        )

    if canonical == "finalize":
        return await finalize_output(
            ctx=ctx,
            patch=str(input_payload["patch"]),
            documentation=str(input_payload["documentation"]),
            trace_id=str(input_payload.get("trace_id", "")),
            schema_version=str(input_payload.get("schema_version", SCHEMA_VERSION)),
        )

    raise ValueError(f"Unsupported skill_name={skill_name}")


@mcp.tool(description="Diagnose the root cause of an issue from problem context, logs, and optional code snippets.")
async def diagnose_code(
    ctx: Context,
    problem_description: Annotated[str, Field(description="Human-readable description of the problem")],
    logs: Annotated[str, Field(description="Relevant log output or stack trace")],
    code_chunks: Annotated[list[str], Field(description="Optional source snippets")],
    trace_id: Annotated[str, Field(description="Trace id for deterministic tracing")] = "",
    schema_version: Annotated[str, Field(description="Schema version")] = SCHEMA_VERSION,
) -> str:
    """Diagnose the root cause of an issue from problem context, logs, and optional code snippets."""
    skill_name = "diagnose"
    trace_id, schema_version = _ensure_meta(trace_id, schema_version)
    input_payload = {
        "problem_description": problem_description,
        "logs": logs,
        "trace_id": trace_id,
        "schema_version": schema_version,
    }

    snapshot = _behaviorist.get_skill_snapshot(skill_name, diagnose.SYSTEM_PROMPT)
    rag_code, rag_code_chunks = _rag_context("code", {"problem": problem_description}, k=4, chunking=snapshot.chunking)
    rag_history, rag_history_chunks = _rag_context("history", {"problem": problem_description}, k=3)
    rag_logs, rag_logs_chunks = _rag_context("logs", {"problem": problem_description}, k=3)
    user_prompt = _append_rag_context(
        diagnose.build_user_message(problem_description, logs, code_chunks),
        rag_code,
        rag_logs,
        rag_history,
    )

    rag_context = {
        "code": rag_code,
        "logs": rag_logs,
        "history": rag_history,
        "chunks": {
            "code": rag_code_chunks,
            "logs": rag_logs_chunks,
            "history": rag_history_chunks,
        },
    }

    _record_snapshot(
        skill_name,
        trace_id,
        schema_version,
        "snapshot_input",
        input_json=input_payload,
        system_prompt=snapshot.system_prompt,
        user_prompt=user_prompt,
        rag_context=rag_context,
        behaviorist_overrides=_behaviorist.get_snapshot_overrides(skill_name),
    )

    try:
        raw = await _sample_json_with_policy(
            ctx,
            snapshot.system_prompt,
            user_prompt,
            on_parse_error=lambda msg: _observe_error(skill_name, "parse_error", input_payload, msg),
            on_sampling=lambda text, attempt: _record_snapshot(
                skill_name,
                trace_id,
                schema_version,
                "snapshot_sampling",
                sampling_attempt=attempt,
                raw_llm_response=text,
            ),
            on_parse_result=lambda parse_result, attempt: _record_snapshot(
                skill_name,
                trace_id,
                schema_version,
                "snapshot_parse",
                parse_attempt=attempt,
                parse_result=parse_result,
                strict_parse=parse_result.get("strict_parse"),
                recovery_parse=parse_result.get("recovery_parse"),
            ),
        )
    except SamplingError as exc:
        _observe_error(skill_name, "sampling_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="sampling_error")
        error_json = _error_payload(skill_name, "sampling_error", "sampling_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json
    except ParseError as exc:
        _observe_error(skill_name, "parse_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="parse_error")
        error_json = _error_payload(skill_name, "parse_error", "json_parse_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json

    try:
        result: Diagnosis = diagnose.parse_response(raw)
        _record_snapshot(
            skill_name,
            trace_id,
            schema_version,
            "snapshot_validation",
            validation_result={"ok": True, "model": "Diagnosis"},
            final_structured_json=result.model_dump(),
        )
    except Exception as exc:  # noqa: BLE001
        _record_snapshot(
            skill_name,
            trace_id,
            schema_version,
            "snapshot_validation",
            validation_result={"ok": False, "error": str(exc), "model": "Diagnosis"},
        )
        _observe_error(skill_name, "validation_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="validation_error")
        error_json = _error_payload(skill_name, "validation_error", "validation_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json

    _rag.ingest("history", result.model_dump_json(), {"type": "diagnosis", "problem": problem_description[:120]})
    _behaviorist.observe(skill_name, input_payload, result.model_dump(), event_type="success")
    _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="success")
    success_json = _success_payload(result.model_dump(), trace_id, schema_version)
    _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(success_json))
    return success_json


@mcp.tool(description="Classify a diagnosis into an action type used by the deterministic SDLC pipeline.")
async def classify_diagnosis(
    ctx: Context,
    diagnosis_json: Annotated[str, Field(description="JSON output from diagnose_code")],
    trace_id: Annotated[str, Field(description="Trace id for deterministic tracing")] = "",
    schema_version: Annotated[str, Field(description="Schema version")] = SCHEMA_VERSION,
) -> str:
    """Classify a diagnosis into an action type used by the deterministic SDLC pipeline."""
    skill_name = "classify"
    trace_id, schema_version = _ensure_meta(trace_id, schema_version)

    try:
        raw_diag = _strip_meta(json.loads(diagnosis_json))
        diag = _diagnosis_from_json(raw_diag)
    except Exception as exc:  # noqa: BLE001
        input_payload = {"diagnosis_json": diagnosis_json, "trace_id": trace_id, "schema_version": schema_version}
        _observe_error(skill_name, "validation_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="validation_error")
        error_json = _error_payload(skill_name, "validation_error", "input_invalid", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json

    input_payload = {"diagnosis": raw_diag, "trace_id": trace_id, "schema_version": schema_version}
    snapshot = _behaviorist.get_skill_snapshot(skill_name, classify.SYSTEM_PROMPT)
    rag_history, rag_history_chunks = _rag_context("history", {"problem": raw_diag.get("analysis", "")}, k=2)
    user_prompt = _append_rag_context(classify.build_user_message(diag), rag_history)

    _record_snapshot(
        skill_name,
        trace_id,
        schema_version,
        "snapshot_input",
        input_json=input_payload,
        system_prompt=snapshot.system_prompt,
        user_prompt=user_prompt,
        rag_context={"history": rag_history, "chunks": {"history": rag_history_chunks}},
        behaviorist_overrides=_behaviorist.get_snapshot_overrides(skill_name),
    )

    try:
        raw = await _sample_json_with_policy(
            ctx,
            snapshot.system_prompt,
            user_prompt,
            on_parse_error=lambda msg: _observe_error(skill_name, "parse_error", input_payload, msg),
            on_sampling=lambda text, attempt: _record_snapshot(
                skill_name,
                trace_id,
                schema_version,
                "snapshot_sampling",
                sampling_attempt=attempt,
                raw_llm_response=text,
            ),
            on_parse_result=lambda parse_result, attempt: _record_snapshot(
                skill_name,
                trace_id,
                schema_version,
                "snapshot_parse",
                parse_attempt=attempt,
                parse_result=parse_result,
                strict_parse=parse_result.get("strict_parse"),
                recovery_parse=parse_result.get("recovery_parse"),
            ),
        )
    except SamplingError as exc:
        _observe_error(skill_name, "sampling_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="sampling_error")
        error_json = _error_payload(skill_name, "sampling_error", "sampling_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json
    except ParseError as exc:
        _observe_error(skill_name, "parse_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="parse_error")
        error_json = _error_payload(skill_name, "parse_error", "json_parse_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json

    try:
        result = classify.parse_response(raw)
        _record_snapshot(
            skill_name,
            trace_id,
            schema_version,
            "snapshot_validation",
            validation_result={"ok": True, "model": "ClassifyResult"},
            final_structured_json=result.model_dump(),
        )
    except Exception as exc:  # noqa: BLE001
        _record_snapshot(
            skill_name,
            trace_id,
            schema_version,
            "snapshot_validation",
            validation_result={"ok": False, "error": str(exc), "model": "ClassifyResult"},
        )
        _observe_error(skill_name, "validation_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="validation_error")
        error_json = _error_payload(skill_name, "validation_error", "validation_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json

    _behaviorist.observe(skill_name, input_payload, result.model_dump(), event_type="success")
    _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="success")
    success_json = _success_payload(result.model_dump(), trace_id, schema_version)
    _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(success_json))
    return success_json


@mcp.tool(description="Compute preflight safety and policy rules for a proposed action and touched files.")
def preflight_check(
    action_type: Annotated[str, Field(description="ActionType from classify_diagnosis")],
    touched_files: Annotated[list[str], Field(description="List of touched files")],
    trace_id: Annotated[str, Field(description="Trace id for deterministic tracing")] = "",
    schema_version: Annotated[str, Field(description="Schema version")] = SCHEMA_VERSION,
) -> str:
    """Compute preflight safety and policy rules for a proposed action and touched files."""
    skill_name = "preflight"
    trace_id, schema_version = _ensure_meta(trace_id, schema_version)
    input_payload = {
        "action_type": action_type,
        "touched_files": touched_files,
        "trace_id": trace_id,
        "schema_version": schema_version,
    }

    _record_snapshot(
        skill_name,
        trace_id,
        schema_version,
        "snapshot_input",
        input_json=input_payload,
        system_prompt="",
        user_prompt="",
        rag_context={},
        behaviorist_overrides=_behaviorist.get_snapshot_overrides(skill_name, action_type=action_type),
    )

    try:
        at = ActionType(action_type)
        result = preflight.compute_rules(at, touched_files)

        patches = _behaviorist.get_rule_patches(action_type)
        if patches:
            result = _apply_preflight_whitelist(result, patches)
    except Exception as exc:  # noqa: BLE001
        _record_snapshot(
            skill_name,
            trace_id,
            schema_version,
            "snapshot_validation",
            validation_result={"ok": False, "error": str(exc), "model": "PreflightResult"},
        )
        _observe_error(skill_name, "validation_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="validation_error")
        error_json = _error_payload(skill_name, "validation_error", "validation_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json

    _record_snapshot(
        skill_name,
        trace_id,
        schema_version,
        "snapshot_validation",
        validation_result={"ok": True, "model": "PreflightResult"},
        final_structured_json=result.model_dump(),
    )

    _rag.ingest("preflight", result.model_dump_json(), {"action_type": action_type})
    _behaviorist.observe(skill_name, input_payload, result.model_dump(), event_type="success")
    _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="success")
    success_json = _success_payload(result.model_dump(), trace_id, schema_version)
    _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(success_json))
    return success_json


@mcp.tool(description="Produce an implementation plan from diagnosis and preflight rules.")
async def plan_implementation(
    ctx: Context,
    diagnosis_json: Annotated[str, Field(description="JSON output from diagnose_code")],
    rules_json: Annotated[str, Field(description="JSON output from preflight_check")],
    trace_id: Annotated[str, Field(description="Trace id for deterministic tracing")] = "",
    schema_version: Annotated[str, Field(description="Schema version")] = SCHEMA_VERSION,
) -> str:
    """Produce an implementation plan from diagnosis and preflight rules."""
    skill_name = "plan"
    trace_id, schema_version = _ensure_meta(trace_id, schema_version)

    try:
        diag_raw = _strip_meta(json.loads(diagnosis_json))
        rules = PreflightResult.model_validate_json(rules_json)
        diag = _diagnosis_from_json(diag_raw)
    except Exception as exc:  # noqa: BLE001
        input_payload = {"trace_id": trace_id, "schema_version": schema_version}
        _observe_error(skill_name, "validation_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="validation_error")
        error_json = _error_payload(skill_name, "validation_error", "input_invalid", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json

    input_payload = {"diagnosis": diag_raw, "trace_id": trace_id, "schema_version": schema_version}
    snapshot = _behaviorist.get_skill_snapshot(skill_name, plan.SYSTEM_PROMPT)
    rag_plans, rag_plan_chunks = _rag_context("plans", {"problem": diag_raw.get("analysis", "")}, k=2)
    rag_docs, rag_doc_chunks = _rag_context("docs", {"problem": diag_raw.get("analysis", "")}, k=2)
    user_prompt = _append_rag_context(plan.build_user_message(diag, rules), rag_plans, rag_docs)

    _record_snapshot(
        skill_name,
        trace_id,
        schema_version,
        "snapshot_input",
        input_json=input_payload,
        system_prompt=snapshot.system_prompt,
        user_prompt=user_prompt,
        rag_context={
            "plans": rag_plans,
            "docs": rag_docs,
            "chunks": {"plans": rag_plan_chunks, "docs": rag_doc_chunks},
        },
        behaviorist_overrides=_behaviorist.get_snapshot_overrides(skill_name),
    )

    try:
        raw = await _sample_json_with_policy(
            ctx,
            snapshot.system_prompt,
            user_prompt,
            on_parse_error=lambda msg: _observe_error(skill_name, "parse_error", input_payload, msg),
            on_sampling=lambda text, attempt: _record_snapshot(
                skill_name,
                trace_id,
                schema_version,
                "snapshot_sampling",
                sampling_attempt=attempt,
                raw_llm_response=text,
            ),
            on_parse_result=lambda parse_result, attempt: _record_snapshot(
                skill_name,
                trace_id,
                schema_version,
                "snapshot_parse",
                parse_attempt=attempt,
                parse_result=parse_result,
                strict_parse=parse_result.get("strict_parse"),
                recovery_parse=parse_result.get("recovery_parse"),
            ),
        )
    except SamplingError as exc:
        _observe_error(skill_name, "sampling_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="sampling_error")
        error_json = _error_payload(skill_name, "sampling_error", "sampling_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json
    except ParseError as exc:
        _observe_error(skill_name, "parse_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="parse_error")
        error_json = _error_payload(skill_name, "parse_error", "json_parse_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json

    try:
        result: Plan = plan.parse_response(raw)
        _record_snapshot(
            skill_name,
            trace_id,
            schema_version,
            "snapshot_validation",
            validation_result={"ok": True, "model": "Plan"},
            final_structured_json=result.model_dump(),
        )
    except Exception as exc:  # noqa: BLE001
        _record_snapshot(
            skill_name,
            trace_id,
            schema_version,
            "snapshot_validation",
            validation_result={"ok": False, "error": str(exc), "model": "Plan"},
        )
        _observe_error(skill_name, "validation_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="validation_error")
        error_json = _error_payload(skill_name, "validation_error", "validation_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json

    _rag.ingest("plans", result.model_dump_json(), {"analysis": diag_raw.get("analysis", "")[:120]})
    _behaviorist.observe(skill_name, input_payload, result.model_dump(), event_type="success")
    _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="success")
    success_json = _success_payload(result.model_dump(), trace_id, schema_version)
    _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(success_json))
    return success_json


@mcp.tool(description="Generate a patch for a single plan step while honoring preflight rules.")
async def implement_plan_step(
    ctx: Context,
    step_json: Annotated[str, Field(description="Single PlanStep JSON from plan_implementation")],
    rules_json: Annotated[str, Field(description="JSON output from preflight_check")],
    code_chunks: Annotated[list[str], Field(description="Optional source snippets")],
    trace_id: Annotated[str, Field(description="Trace id for deterministic tracing")] = "",
    schema_version: Annotated[str, Field(description="Schema version")] = SCHEMA_VERSION,
) -> str:
    """Generate a patch for a single plan step while honoring preflight rules."""
    skill_name = "implement_step"
    trace_id, schema_version = _ensure_meta(trace_id, schema_version)

    try:
        step_payload = _strip_meta(json.loads(step_json))
        step = PlanStep.model_validate(step_payload)
        rules = PreflightResult.model_validate_json(rules_json)
    except Exception as exc:  # noqa: BLE001
        input_payload = {"trace_id": trace_id, "schema_version": schema_version}
        _observe_error(skill_name, "validation_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="validation_error")
        error_json = _error_payload(skill_name, "validation_error", "input_invalid", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json

    chunks = code_chunks or []
    input_payload = {"step": step.model_dump(), "trace_id": trace_id, "schema_version": schema_version}
    snapshot = _behaviorist.get_skill_snapshot(skill_name, implement_step.SYSTEM_PROMPT)

    rag_code_entries: list[dict[str, Any]] = []

    for file_path in step.files:
        rag_code, rag_code_chunks = _rag_context("code", {"path": file_path}, k=5, chunking=snapshot.chunking)
        if rag_code:
            chunks = [rag_code] + chunks
            rag_code_entries.append({"path": file_path, "context": rag_code, "chunks": rag_code_chunks})

    user_prompt = implement_step.build_user_message(step, chunks, rules)

    _record_snapshot(
        skill_name,
        trace_id,
        schema_version,
        "snapshot_input",
        input_json=input_payload,
        system_prompt=snapshot.system_prompt,
        user_prompt=user_prompt,
        rag_context={"code": rag_code_entries},
        behaviorist_overrides=_behaviorist.get_snapshot_overrides(skill_name),
    )

    try:
        raw = await _sample_json_with_policy(
            ctx,
            snapshot.system_prompt,
            user_prompt,
            on_parse_error=lambda msg: _observe_error(skill_name, "parse_error", input_payload, msg),
            on_sampling=lambda text, attempt: _record_snapshot(
                skill_name,
                trace_id,
                schema_version,
                "snapshot_sampling",
                sampling_attempt=attempt,
                raw_llm_response=text,
            ),
            on_parse_result=lambda parse_result, attempt: _record_snapshot(
                skill_name,
                trace_id,
                schema_version,
                "snapshot_parse",
                parse_attempt=attempt,
                parse_result=parse_result,
                strict_parse=parse_result.get("strict_parse"),
                recovery_parse=parse_result.get("recovery_parse"),
            ),
        )
    except SamplingError as exc:
        _observe_error(skill_name, "sampling_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="sampling_error")
        error_json = _error_payload(skill_name, "sampling_error", "sampling_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json
    except ParseError as exc:
        _observe_error(skill_name, "parse_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="parse_error")
        error_json = _error_payload(skill_name, "parse_error", "json_parse_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json

    try:
        result = implement_step.parse_response(raw)
        _record_snapshot(
            skill_name,
            trace_id,
            schema_version,
            "snapshot_validation",
            validation_result={"ok": True, "model": "Patch"},
            final_structured_json=result.model_dump(),
        )
    except Exception as exc:  # noqa: BLE001
        _record_snapshot(
            skill_name,
            trace_id,
            schema_version,
            "snapshot_validation",
            validation_result={"ok": False, "error": str(exc), "model": "Patch"},
        )
        _observe_error(skill_name, "validation_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="validation_error")
        error_json = _error_payload(skill_name, "validation_error", "validation_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json

    _behaviorist.observe(skill_name, input_payload, result.model_dump(), event_type="success")
    _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="success")
    success_json = _success_payload(result.model_dump(), trace_id, schema_version)
    _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(success_json))
    return success_json


@mcp.tool(description="Review a candidate patch against deterministic checks and policy constraints.")
async def review_patch(
    ctx: Context,
    patch: Annotated[str, Field(description="Unified diff patch from implement_plan_step")],
    rules_json: Annotated[str, Field(description="JSON output from preflight_check")],
    trace_id: Annotated[str, Field(description="Trace id for deterministic tracing")] = "",
    schema_version: Annotated[str, Field(description="Schema version")] = SCHEMA_VERSION,
) -> str:
    """Review a candidate patch against deterministic checks and policy constraints."""
    from mastermind_mcp.schemas import ReviewResult

    skill_name = "review"
    trace_id, schema_version = _ensure_meta(trace_id, schema_version)
    input_payload = {"patch_length": len(patch), "trace_id": trace_id, "schema_version": schema_version}

    try:
        rules = PreflightResult.model_validate_json(rules_json)
    except Exception as exc:  # noqa: BLE001
        _observe_error(skill_name, "validation_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="validation_error")
        error_json = _error_payload(skill_name, "validation_error", "input_invalid", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json

    _record_snapshot(
        skill_name,
        trace_id,
        schema_version,
        "snapshot_input",
        input_json=input_payload,
        system_prompt="",
        user_prompt=review.build_user_message(patch, rules),
        rag_context={},
        behaviorist_overrides=_behaviorist.get_snapshot_overrides(skill_name),
    )

    det_issues = review.deterministic_check(patch, rules)
    if det_issues:
        result = ReviewResult(approved=False, issues=det_issues)
        _record_snapshot(
            skill_name,
            trace_id,
            schema_version,
            "snapshot_validation",
            validation_result={"ok": True, "model": "ReviewResult", "deterministic_only": True},
            final_structured_json=result.model_dump(),
        )
        _behaviorist.observe(skill_name, input_payload, result.model_dump(), event_type="success")
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="success")
        success_json = _success_payload(result.model_dump(), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(success_json))
        return success_json

    snapshot = _behaviorist.get_skill_snapshot(skill_name, review.SYSTEM_PROMPT)
    review_user_prompt = review.build_user_message(patch, rules)
    _record_snapshot(
        skill_name,
        trace_id,
        schema_version,
        "snapshot_input",
        input_json=input_payload,
        system_prompt=snapshot.system_prompt,
        user_prompt=review_user_prompt,
        rag_context={},
        behaviorist_overrides=_behaviorist.get_snapshot_overrides(skill_name),
    )

    try:
        raw = await _sample_json_with_policy(
            ctx,
            snapshot.system_prompt,
            review_user_prompt,
            on_parse_error=lambda msg: _observe_error(skill_name, "parse_error", input_payload, msg),
            on_sampling=lambda text, attempt: _record_snapshot(
                skill_name,
                trace_id,
                schema_version,
                "snapshot_sampling",
                sampling_attempt=attempt,
                raw_llm_response=text,
            ),
            on_parse_result=lambda parse_result, attempt: _record_snapshot(
                skill_name,
                trace_id,
                schema_version,
                "snapshot_parse",
                parse_attempt=attempt,
                parse_result=parse_result,
                strict_parse=parse_result.get("strict_parse"),
                recovery_parse=parse_result.get("recovery_parse"),
            ),
        )
    except SamplingError as exc:
        _observe_error(skill_name, "sampling_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="sampling_error")
        error_json = _error_payload(skill_name, "sampling_error", "sampling_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json
    except ParseError as exc:
        _observe_error(skill_name, "parse_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="parse_error")
        error_json = _error_payload(skill_name, "parse_error", "json_parse_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json

    try:
        result = review.parse_response(raw)
        _record_snapshot(
            skill_name,
            trace_id,
            schema_version,
            "snapshot_validation",
            validation_result={"ok": True, "model": "ReviewResult"},
            final_structured_json=result.model_dump(),
        )
    except Exception as exc:  # noqa: BLE001
        _record_snapshot(
            skill_name,
            trace_id,
            schema_version,
            "snapshot_validation",
            validation_result={"ok": False, "error": str(exc), "model": "ReviewResult"},
        )
        _observe_error(skill_name, "validation_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="validation_error")
        error_json = _error_payload(skill_name, "validation_error", "validation_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json

    _behaviorist.observe(skill_name, input_payload, result.model_dump(), event_type="success")
    _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="success")
    success_json = _success_payload(result.model_dump(), trace_id, schema_version)
    _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(success_json))
    return success_json


@mcp.tool(description="Finalize the approved patch output and update documentation context.")
async def finalize_output(
    ctx: Context,
    patch: Annotated[str, Field(description="Approved patch from review_patch")],
    documentation: Annotated[str, Field(description="Existing documentation context to update")],
    trace_id: Annotated[str, Field(description="Trace id for deterministic tracing")] = "",
    schema_version: Annotated[str, Field(description="Schema version")] = SCHEMA_VERSION,
) -> str:
    """Finalize the approved patch output and update documentation context."""
    skill_name = "finalize"
    trace_id, schema_version = _ensure_meta(trace_id, schema_version)
    input_payload = {"patch_length": len(patch), "trace_id": trace_id, "schema_version": schema_version}

    snapshot = _behaviorist.get_skill_snapshot(skill_name, finalize.SYSTEM_PROMPT)
    rag_docs, rag_doc_chunks = _rag_context("docs", k=3)
    user_prompt = _append_rag_context(finalize.build_user_message(patch, documentation), rag_docs)

    _record_snapshot(
        skill_name,
        trace_id,
        schema_version,
        "snapshot_input",
        input_json=input_payload,
        system_prompt=snapshot.system_prompt,
        user_prompt=user_prompt,
        rag_context={"docs": rag_docs, "chunks": {"docs": rag_doc_chunks}},
        behaviorist_overrides=_behaviorist.get_snapshot_overrides(skill_name),
    )

    try:
        raw = await _sample_json_with_policy(
            ctx,
            snapshot.system_prompt,
            user_prompt,
            on_parse_error=lambda msg: _observe_error(skill_name, "parse_error", input_payload, msg),
            on_sampling=lambda text, attempt: _record_snapshot(
                skill_name,
                trace_id,
                schema_version,
                "snapshot_sampling",
                sampling_attempt=attempt,
                raw_llm_response=text,
            ),
            on_parse_result=lambda parse_result, attempt: _record_snapshot(
                skill_name,
                trace_id,
                schema_version,
                "snapshot_parse",
                parse_attempt=attempt,
                parse_result=parse_result,
                strict_parse=parse_result.get("strict_parse"),
                recovery_parse=parse_result.get("recovery_parse"),
            ),
        )
    except SamplingError as exc:
        _observe_error(skill_name, "sampling_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="sampling_error")
        error_json = _error_payload(skill_name, "sampling_error", "sampling_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json
    except ParseError as exc:
        _observe_error(skill_name, "parse_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="parse_error")
        error_json = _error_payload(skill_name, "parse_error", "json_parse_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json

    try:
        result = finalize.parse_response(raw)
        _record_snapshot(
            skill_name,
            trace_id,
            schema_version,
            "snapshot_validation",
            validation_result={"ok": True, "model": "FinalOutput"},
            final_structured_json=result.model_dump(),
        )
    except Exception as exc:  # noqa: BLE001
        _record_snapshot(
            skill_name,
            trace_id,
            schema_version,
            "snapshot_validation",
            validation_result={"ok": False, "error": str(exc), "model": "FinalOutput"},
        )
        _observe_error(skill_name, "validation_error", input_payload, str(exc))
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="validation_error")
        error_json = _error_payload(skill_name, "validation_error", "validation_failed", str(exc), trace_id, schema_version)
        _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(error_json))
        return error_json

    _behaviorist.observe(skill_name, input_payload, result.model_dump(), event_type="success")
    _record_snapshot(skill_name, trace_id, schema_version, "snapshot_behavior", event_type="success")
    success_json = _success_payload(result.model_dump(), trace_id, schema_version)
    _record_snapshot(skill_name, trace_id, schema_version, "snapshot_output", output_payload=json.loads(success_json))
    return success_json


@mcp.tool(description="Replay a trace deterministically from stored snapshots without calling the LLM.")
def replay_trace(
    trace_id: Annotated[str, Field(description="Trace id to replay deterministically")],
) -> str:
    """Replay a trace deterministically from stored snapshots without calling the LLM."""
    replay = replay_trace_impl(trace_id)
    return json.dumps(replay, indent=2, ensure_ascii=False)


@mcp.tool(description="Compare two trace timelines and report deterministic output differences.")
def diff_traces(
    trace_id_a: Annotated[str, Field(description="First trace id")],
    trace_id_b: Annotated[str, Field(description="Second trace id")],
) -> str:
    """Compare two trace timelines and report deterministic output differences."""
    diff = diff_traces_impl(trace_id_a, trace_id_b)
    return json.dumps(diff, indent=2, ensure_ascii=False)


@mcp.tool(description="Execute a skill, replay the trace, and save final output as a golden case.")
async def generate_golden(
    ctx: Context,
    skill_name: Annotated[str, Field(description="Skill name to execute")],
    input_json: Annotated[str, Field(description="Skill input JSON")],
    case_name: Annotated[str, Field(description="Golden case name")],
) -> str:
    """Execute a skill, replay the trace, and save final output as a golden case."""
    canonical = _normalize_skill_name(skill_name)
    input_payload = json.loads(input_json)
    if not isinstance(input_payload, dict):
        raise ValueError("input_json must decode to object")

    trace_id = str(input_payload.get("trace_id") or uuid.uuid4())
    schema_version = str(input_payload.get("schema_version") or SCHEMA_VERSION)
    input_payload["trace_id"] = trace_id
    input_payload["schema_version"] = schema_version

    result_text = await _execute_skill_by_name(ctx, canonical, input_payload)
    result_payload = json.loads(result_text)
    if isinstance(result_payload, dict) and "error" in result_payload:
        raise ValueError(f"Skill execution failed: {result_payload['error']}")

    replay = replay_trace_impl(trace_id)
    final_output = canonical_final_output(replay["final_output"])
    save_golden_output(canonical, case_name, final_output)
    register_case(
        canonical,
        case_name,
        _sanitize_case_input(input_payload),
        extract_sampling_responses(replay.get("timeline", [])),
    )

    rel_file = Path("golden") / canonical / f"{case_name}.json"
    return json.dumps(
        {
            "trace_id": trace_id,
            "golden_file": rel_file.as_posix(),
        },
        indent=2,
        ensure_ascii=False,
    )


@mcp.tool(description="Execute a skill and compare replayed final output with an existing golden case.")
async def check_golden(
    ctx: Context,
    skill_name: Annotated[str, Field(description="Skill name to execute")],
    input_json: Annotated[str, Field(description="Skill input JSON")],
    case_name: Annotated[str, Field(description="Golden case name")],
) -> str:
    """Execute a skill and compare replayed final output with an existing golden case."""
    canonical = _normalize_skill_name(skill_name)
    input_payload = json.loads(input_json)
    if not isinstance(input_payload, dict):
        raise ValueError("input_json must decode to object")

    trace_id = str(input_payload.get("trace_id") or uuid.uuid4())
    schema_version = str(input_payload.get("schema_version") or SCHEMA_VERSION)
    input_payload["trace_id"] = trace_id
    input_payload["schema_version"] = schema_version

    await _execute_skill_by_name(ctx, canonical, input_payload)
    replay = replay_trace_impl(trace_id)
    actual_output = canonical_final_output(replay["final_output"])
    expected_output = load_golden_output(canonical, case_name)

    differences = diff_outputs(expected_output, actual_output)
    return json.dumps(
        {
            "match": len(differences) == 0,
            "differences": differences,
        },
        indent=2,
        ensure_ascii=False,
    )


@mcp.tool(description="Ingest content into the RAG store under a selected topic with optional metadata.")
def rag_ingest(
    topic: Annotated[str, Field(description="Topic: code | logs | history | docs | plans | preflight")],
    content: Annotated[str, Field(description="Content to store")],
    metadata_json: Annotated[str, Field(description="Metadata JSON. For code include path") ] = "{}",
) -> str:
    """Ingest content into the RAG store under a selected topic with optional metadata."""
    metadata = json.loads(metadata_json)
    _rag.ingest(topic, content, metadata, chunking=ChunkingConfig())
    return json.dumps({"status": "ingested", "topic": topic, "chars": len(content)}, ensure_ascii=False)


@mcp.tool(description="Query the RAG store by topic and filters and return the most relevant chunks.")
def rag_query(
    topic: Annotated[str, Field(description="Topic to query")],
    filters_json: Annotated[str, Field(description="JSON filters: {keywords, path, problem}")] = "{}",
    k: Annotated[int, Field(description="Max results", ge=1, le=20)] = 5,
) -> str:
    """Query the RAG store by topic and filters and return the most relevant chunks."""
    filters = json.loads(filters_json)
    chunks = _rag.query(topic, filters, k)
    return json.dumps(
        [{"topic": c.topic, "content": c.content, "metadata": c.metadata} for c in chunks],
        indent=2,
        ensure_ascii=False,
    )


@mcp.tool(description="Return current Behaviorist overrides for prompts, chunking, and rules.")
def behaviorist_get_overrides() -> str:
    """Return current Behaviorist overrides for prompts, chunking, and preflight rules."""
    return json.dumps(_behaviorist.get_current_overrides(), indent=2, ensure_ascii=False)


@mcp.tool(description="Override the system prompt used by a selected skill.")
def behaviorist_update_prompt(
    skill_name: Annotated[str, Field(description="Skill name to override SYSTEM prompt for")],
    new_system_prompt: Annotated[str, Field(description="New SYSTEM prompt text")],
) -> str:
    """Override the system prompt used by a selected skill."""
    _behaviorist.update_prompt(skill_name, new_system_prompt)
    return json.dumps({"status": "updated", "skill": skill_name, "target": "system_prompt"})


@mcp.tool(description="Append a suffix to the system prompt for a selected skill.")
def behaviorist_add_prompt_suffix(
    skill_name: Annotated[str, Field(description="Skill name")],
    suffix: Annotated[str, Field(description="Suffix appended to SYSTEM prompt")],
) -> str:
    """Append a suffix to the system prompt for a selected skill."""
    _behaviorist.add_prompt_suffix(skill_name, suffix)
    return json.dumps({"status": "suffix_added", "skill": skill_name, "target": "system_prompt"})


@mcp.tool(description="Update Behaviorist chunking settings for a selected skill.")
def behaviorist_update_chunking(
    skill_name: Annotated[str, Field(description="Skill name")],
    max_chunk_size: Annotated[int, Field(description="Max lines per chunk", ge=10, le=500)],
    overlap: Annotated[int, Field(description="Overlap lines", ge=0, le=50)],
) -> str:
    """Update Behaviorist chunking settings for a selected skill."""
    _behaviorist.update_chunking(skill_name, max_chunk_size, overlap)
    return json.dumps(
        {
            "status": "chunking_updated",
            "skill": skill_name,
            "max_chunk_size": max_chunk_size,
            "overlap": overlap,
        }
    )


@mcp.tool(description="Patch preflight rule whitelist/blacklist behavior for a selected action type.")
def behaviorist_patch_preflight_rules(
    action_type: Annotated[str, Field(description="ActionType")],
    patches_json: Annotated[str, Field(description="Patch dict JSON")],
) -> str:
    """Patch preflight rule behavior for a selected action type."""
    patches = json.loads(patches_json)
    _behaviorist.patch_preflight_rules(action_type, patches)
    return json.dumps({"status": "rules_patched", "action_type": action_type}, ensure_ascii=False)


@mcp.tool(description="Reset Behaviorist overrides for one skill or all skills.")
def behaviorist_reset(
    skill_name: Annotated[str, Field(description="Skill name (empty resets all)")] = "",
) -> str:
    """Reset Behaviorist overrides for one skill or all skills."""
    _behaviorist.reset_overrides(skill_name or None)
    return json.dumps({"status": "reset", "scope": skill_name or "all"})


@mcp.tool(description="Return recent Behaviorist observation logs.")
def get_behavior_logs(
    n: Annotated[int, Field(description="Number of entries", ge=1, le=200)] = 20,
) -> str:
    """Return recent Behaviorist observation logs."""
    return json.dumps(_behaviorist.get_recent_logs(n), indent=2, ensure_ascii=False)


@mcp.tool(description="Analyze a Behaviorist observation event from input/output payloads.")
def behaviorist_analyze(
    skill_name: Annotated[str, Field(description="Skill name")],
    input_json: Annotated[str, Field(description="Input JSON")],
    output_json: Annotated[str, Field(description="Output JSON")],
    event_type: Annotated[str, Field(description="Event type")] = "success",
) -> str:
    """Analyze a Behaviorist observation event from input and output payloads."""
    report = _behaviorist.observe(
        skill_name,
        json.loads(input_json),
        json.loads(output_json),
        event_type=event_type,
    )
    return report.model_dump_json(indent=2)


def main() -> None:
    transport = os.environ.get("MCP_TRANSPORT", "stdio")
    mount_path = os.environ.get("MCP_MOUNT_PATH")
    if mount_path:
        mcp.run(transport=transport, mount_path=mount_path)
    else:
        mcp.run(transport=transport)


if __name__ == "__main__":
    main()
