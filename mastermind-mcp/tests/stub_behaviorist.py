from __future__ import annotations

from pathlib import Path
from typing import Any

from mastermind_mcp.behaviorist import Behaviorist


class StubBehaviorist(Behaviorist):
    """Spy wrapper that uses real Behaviorist logic and records observe calls."""

    def __init__(self, log_path: Path, overrides_path: Path) -> None:
        super().__init__(log_path=log_path, overrides_path=overrides_path)
        self.observe_calls: list[dict[str, Any]] = []

    def observe(
        self,
        skill_name: str,
        input_data: dict[str, Any],
        output_data: dict[str, Any],
        event_type: str = "success",
    ):
        self.observe_calls.append(
            {
                "skill_name": skill_name,
                "input": input_data,
                "output": output_data,
                "event_type": event_type,
            }
        )
        return super().observe(skill_name, input_data, output_data, event_type=event_type)
