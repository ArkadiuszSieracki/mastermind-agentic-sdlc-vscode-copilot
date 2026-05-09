from __future__ import annotations

from dataclasses import dataclass
from types import SimpleNamespace


class StubSamplingError(Exception):
    pass


@dataclass
class SampleCall:
    user_prompt: str
    system_prompt: str
    max_tokens: int


class StubLLM:
    """Deterministic ctx.sample stub with scripted responses/exceptions."""

    def __init__(self, scripted: list[object]) -> None:
        self._scripted = list(scripted)
        self.calls: list[SampleCall] = []

    @property
    def call_count(self) -> int:
        return len(self.calls)

    @property
    def retry_count(self) -> int:
        return max(0, self.call_count - 1)

    async def sample(self, user_prompt: str, system_prompt: str, max_tokens: int = 4096):
        self.calls.append(SampleCall(user_prompt=user_prompt, system_prompt=system_prompt, max_tokens=max_tokens))

        if not self._scripted:
            raise RuntimeError("StubLLM exhausted scripted responses")

        next_item = self._scripted.pop(0)
        if isinstance(next_item, Exception):
            raise next_item

        return SimpleNamespace(text=str(next_item))
