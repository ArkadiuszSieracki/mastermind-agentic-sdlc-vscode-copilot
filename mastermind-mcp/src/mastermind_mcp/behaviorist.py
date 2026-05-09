"""Behaviorist meta-layer — observes, learns, and actively modifies the pipeline.

Role in the architecture
------------------------
The Behaviorist is NOT a skill.  It sits *around* every skill call:

    ┌─────────────────────────────────────────────────┐
    │  Behaviorist.pre_skill()                        │
    │    → may override system prompt                 │
    │    → may tighten/loosen preflight rules         │
    │    → may adjust RAG chunking config             │
    ├─────────────────────────────────────────────────┤
    │  [skill executes: RAG → LLM → Pydantic parse]  │
    ├─────────────────────────────────────────────────┤
    │  Behaviorist.observe()                          │
    │    → logs input/output                          │
    │    → detects anomaly patterns                   │
    │    → updates overrides for next call            │
    └─────────────────────────────────────────────────┘

Modifiable axes
---------------
1. Prompt overrides   – per-skill system prompt replacement or suffix injection
2. Chunking config    – per-skill max chunk size / overlap
3. Preflight rules    – per-action-type rule patches (tighten / relax)
"""

from __future__ import annotations

import json
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from mastermind_mcp.rag import ChunkingConfig
from mastermind_mcp.schemas import BehaviorReport

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------

_LOG_PATH = Path(__file__).parent.parent.parent.parent / "behavior_logs.jsonl"
_OVERRIDES_PATH = Path(__file__).parent.parent.parent.parent / "behaviorist_overrides.json"

_EMPTY_PATCH_THRESHOLD = 2
_REVIEW_FAIL_THRESHOLD = 3
_MISSING_VARIANTS_THRESHOLD = 2
_PREFLIGHT_PATCH_WHITELIST = {
    "max_lines_per_file",
    "allow_missing_xml_docs",
    "allow_large_diff",
}


@dataclass(frozen=True)
class SkillSnapshot:
    system_prompt: str
    chunking: ChunkingConfig


# ---------------------------------------------------------------------------
# Behaviorist
# ---------------------------------------------------------------------------

class Behaviorist:
    """
    Meta-layer that observes every skill call and actively corrects the pipeline
    by modifying prompts, chunking configs, and preflight rules.
    """

    def __init__(
        self,
        log_path: Path | None = None,
        overrides_path: Path | None = None,
    ) -> None:
        self._log_path = log_path or _LOG_PATH
        self._overrides_path = overrides_path or _OVERRIDES_PATH
        self._log_path.parent.mkdir(parents=True, exist_ok=True)

        # Rolling counters (reset on restart)
        self._consecutive_empty_patches: int = 0
        self._consecutive_review_fails: int = 0
        self._missing_variants_count: int = 0

        # Mutable overrides — loaded from disk and updated at runtime
        self._prompt_overrides: dict[str, str] = {}
        self._prompt_suffixes: dict[str, str] = {}
        self._chunking_overrides: dict[str, ChunkingConfig] = {}
        self._rule_patches: dict[str, dict] = {}

        self._load_overrides()

    # ------------------------------------------------------------------
    # PRE-SKILL: called before LLM sampling
    # ------------------------------------------------------------------

    def pre_skill(self, skill_name: str, base_system_prompt: str) -> str:
        """Return the system prompt to actually use — may be overridden/suffixed."""
        if skill_name in self._prompt_overrides:
            return self._prompt_overrides[skill_name]
        suffix = self._prompt_suffixes.get(skill_name, "")
        return (base_system_prompt + "\n\n" + suffix).rstrip() if suffix else base_system_prompt

    def get_skill_snapshot(self, skill_name: str, base_system_prompt: str) -> SkillSnapshot:
        """Return immutable per-call snapshot used by the server for deterministic execution."""
        return SkillSnapshot(
            system_prompt=self.pre_skill(skill_name, base_system_prompt),
            chunking=self.get_chunking_config(skill_name),
        )

    def get_chunking_config(self, skill_name: str) -> ChunkingConfig:
        """Return chunking config for a skill (possibly overridden)."""
        return self._chunking_overrides.get(skill_name, ChunkingConfig())

    def get_rule_patches(self, action_type: str) -> dict:
        """Return preflight rule patches for an action type."""
        return self._rule_patches.get(action_type, {})

    # ------------------------------------------------------------------
    # POST-SKILL: called after LLM sampling + Pydantic parse
    # ------------------------------------------------------------------

    def observe(
        self,
        skill_name: str,
        input_data: dict[str, Any],
        output_data: dict[str, Any],
        event_type: str = "success",
    ) -> BehaviorReport:
        """Log, detect patterns, auto-correct overrides. Returns a BehaviorReport."""
        pattern, score, recs = self._detect(skill_name, input_data, output_data)
        self._apply_corrections(skill_name, pattern)

        report = BehaviorReport(
            skill_name=skill_name,
            pattern_detected=pattern,
            anomaly_score=score,
            recommendations=recs,
            raw_log={"event_type": event_type, "input": input_data, "output": output_data},
        )
        self._persist_log(report)
        return report

    # Legacy alias
    def analyze(
        self,
        skill_name: str,
        input_data: dict,
        output_data: dict,
        event_type: str = "success",
    ) -> BehaviorReport:
        return self.observe(skill_name, input_data, output_data, event_type=event_type)

    # ------------------------------------------------------------------
    # Runtime modification API (exposed as MCP tools in server.py)
    # ------------------------------------------------------------------

    def update_prompt(self, skill_name: str, new_system_prompt: str) -> None:
        self._prompt_overrides[skill_name] = new_system_prompt
        self._save_overrides()

    def add_prompt_suffix(self, skill_name: str, suffix: str) -> None:
        self._prompt_suffixes[skill_name] = suffix
        self._save_overrides()

    def update_chunking(self, skill_name: str, max_chunk_size: int, overlap: int) -> None:
        self._chunking_overrides[skill_name] = ChunkingConfig(
            max_chunk_size=max_chunk_size, overlap=overlap
        )
        self._save_overrides()

    def patch_preflight_rules(self, action_type: str, patches: dict) -> None:
        existing = self._rule_patches.get(action_type, {})
        valid = {k: v for k, v in patches.items() if k in _PREFLIGHT_PATCH_WHITELIST}
        violations = [k for k in patches.keys() if k not in _PREFLIGHT_PATCH_WHITELIST]
        existing.update(valid)
        self._rule_patches[action_type] = existing

        if violations:
            violation_log = {
                "action_type": action_type,
                "invalid_patch_keys": violations,
                "allowed_keys": sorted(_PREFLIGHT_PATCH_WHITELIST),
            }
            self._persist_log(
                BehaviorReport(
                    skill_name="behaviorist.patch_preflight_rules",
                    pattern_detected="PREFLIGHT_PATCH_VIOLATION",
                    anomaly_score=0.4,
                    recommendations=[
                        "Use only whitelisted patch keys for deterministic preflight behavior."
                    ],
                    raw_log={"event_type": "policy_violation", "input": patches, "output": violation_log},
                )
            )

        self._save_overrides()

    def reset_overrides(self, skill_name: str | None = None) -> None:
        if skill_name:
            self._prompt_overrides.pop(skill_name, None)
            self._prompt_suffixes.pop(skill_name, None)
            self._chunking_overrides.pop(skill_name, None)
        else:
            self._prompt_overrides.clear()
            self._prompt_suffixes.clear()
            self._chunking_overrides.clear()
            self._rule_patches.clear()
        self._save_overrides()

    def get_recent_logs(self, n: int = 20) -> list[dict[str, Any]]:
        if not self._log_path.exists():
            return []
        lines = self._log_path.read_text(encoding="utf-8").splitlines()
        return [json.loads(l) for l in lines[-n:] if l.strip()]

    def get_current_overrides(self) -> dict[str, Any]:
        return {
            "prompt_overrides": list(self._prompt_overrides.keys()),
            "prompt_suffixes": list(self._prompt_suffixes.keys()),
            "chunking_overrides": {
                k: {"max_chunk_size": v.max_chunk_size, "overlap": v.overlap}
                for k, v in self._chunking_overrides.items()
            },
            "rule_patches": self._rule_patches,
        }

    def get_snapshot_overrides(self, skill_name: str, action_type: str | None = None) -> dict[str, Any]:
        """Return deterministic override snapshot for replay/auditing."""
        chunk = self.get_chunking_config(skill_name)
        return {
            "skill_name": skill_name,
            "prompt_override": self._prompt_overrides.get(skill_name),
            "prompt_suffix": self._prompt_suffixes.get(skill_name, ""),
            "chunking": {
                "max_chunk_size": chunk.max_chunk_size,
                "overlap": chunk.overlap,
                "strip_comments": chunk.strip_comments,
            },
            "rule_patches": self.get_rule_patches(action_type or "") if action_type else {},
        }

    # ------------------------------------------------------------------
    # Pattern detection
    # ------------------------------------------------------------------

    def _detect(
        self,
        skill_name: str,
        input_data: dict[str, Any],
        output_data: dict[str, Any],
    ) -> tuple[str | None, float, list[str]]:
        pattern: str | None = None
        score: float = 0.0
        recs: list[str] = []

        if skill_name == "implement_step":
            patch = output_data.get("patch", "")
            if not patch or not patch.strip():
                self._consecutive_empty_patches += 1
            else:
                self._consecutive_empty_patches = 0
            if self._consecutive_empty_patches >= _EMPTY_PATCH_THRESHOLD:
                pattern = "EMPTY_PATCH_LOOP"
                score = 0.85
                recs += [
                    "LLM returns empty patches — injecting explicit diff-format reminder.",
                    "Consider reducing chunk size so context fits within token limit.",
                ]

        elif skill_name == "review":
            approved = output_data.get("approved", True)
            if not approved:
                self._consecutive_review_fails += 1
            else:
                self._consecutive_review_fails = 0
            if self._consecutive_review_fails >= _REVIEW_FAIL_THRESHOLD:
                pattern = "REVIEW_FAIL_LOOP"
                score = 0.9
                recs += [
                    "Review keeps failing — injecting rule-relaxation hint into implement_step.",
                    "Check forbidden_patterns: may be too broad.",
                ]

        elif skill_name == "diagnose":
            variants = output_data.get("variants", [])
            if len(variants) < 2:
                self._missing_variants_count += 1
            else:
                self._missing_variants_count = 0
            if self._missing_variants_count >= _MISSING_VARIANTS_THRESHOLD:
                pattern = "INSUFFICIENT_VARIANTS"
                score = 0.5
                recs.append("diagnose produces <2 variants — injecting 'produce 3 variants' reminder.")

        elif skill_name == "classify":
            if not output_data.get("action_type"):
                pattern = "MISSING_ACTION_TYPE"
                score = 0.95
                recs.append("classify returned no action_type — check JSON schema compliance.")

        return pattern, score, recs

    # ------------------------------------------------------------------
    # Auto-corrections
    # ------------------------------------------------------------------

    def _apply_corrections(self, skill_name: str, pattern: str | None) -> None:
        if pattern == "EMPTY_PATCH_LOOP":
            self.add_prompt_suffix(
                "implement_step",
                "IMPORTANT: You MUST return a valid unified diff in the 'patch' field. "
                "Never return an empty string. If no change is needed, explain in 'explanation' "
                "but still return the original lines as context in 'patch'.",
            )
            current = self._chunking_overrides.get("implement_step", ChunkingConfig())
            self.update_chunking(
                "implement_step",
                max(40, current.max_chunk_size - 20),
                current.overlap,
            )

        elif pattern == "REVIEW_FAIL_LOOP":
            self.add_prompt_suffix(
                "implement_step",
                "CRITICAL: Previous patch was rejected in review. Re-read all rules carefully. "
                "Pay special attention to forbidden patterns and line count limits.",
            )

        elif pattern == "INSUFFICIENT_VARIANTS":
            self.add_prompt_suffix(
                "diagnose",
                "You MUST produce exactly 3 repair variants (A, B, C). Do not stop at 1 or 2.",
            )

    # ------------------------------------------------------------------
    # Persistence
    # ------------------------------------------------------------------

    def _persist_log(self, report: BehaviorReport) -> None:
        entry = {"ts": time.time(), **report.model_dump()}
        with self._log_path.open("a", encoding="utf-8") as fh:
            fh.write(json.dumps(entry, ensure_ascii=False) + "\n")

    def _save_overrides(self) -> None:
        data = {
            "prompt_overrides": self._prompt_overrides,
            "prompt_suffixes": self._prompt_suffixes,
            "chunking_overrides": {
                k: {"max_chunk_size": v.max_chunk_size, "overlap": v.overlap}
                for k, v in self._chunking_overrides.items()
            },
            "rule_patches": self._rule_patches,
        }
        self._overrides_path.parent.mkdir(parents=True, exist_ok=True)
        self._overrides_path.write_text(
            json.dumps(data, indent=2, ensure_ascii=False), encoding="utf-8"
        )

    def _load_overrides(self) -> None:
        if not self._overrides_path.exists():
            return
        try:
            data = json.loads(self._overrides_path.read_text(encoding="utf-8"))
            self._prompt_overrides = data.get("prompt_overrides", {})
            self._prompt_suffixes = data.get("prompt_suffixes", {})
            for k, v in data.get("chunking_overrides", {}).items():
                self._chunking_overrides[k] = ChunkingConfig(**v)
            self._rule_patches = data.get("rule_patches", {})
        except (json.JSONDecodeError, KeyError):
            pass

