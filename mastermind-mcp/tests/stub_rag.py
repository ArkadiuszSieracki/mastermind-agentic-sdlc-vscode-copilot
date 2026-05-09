from __future__ import annotations

from dataclasses import dataclass
from typing import Any

from mastermind_mcp.rag import ChunkingConfig


@dataclass
class QueryCall:
    topic: str
    filters: dict[str, Any] | None
    k: int
    chunking: ChunkingConfig | None


class StubRAG:
    """Deterministic RAG stub returning minimal, inspectable context."""

    def __init__(self, code_text: str = "") -> None:
        self.code_text = code_text or "L1\nL2\nL3\nL4\nL5"
        self.query_calls: list[QueryCall] = []
        self.ingested: list[tuple[str, str, dict[str, Any]]] = []

    def ingest(self, topic: str, content: str, metadata: dict[str, Any] | None = None, chunking: ChunkingConfig | None = None) -> None:
        self.ingested.append((topic, content, metadata or {}))

    def query(self, topic: str, filters: dict[str, Any] | None = None, k: int = 5, chunking: ChunkingConfig | None = None):
        self.query_calls.append(QueryCall(topic=topic, filters=filters, k=k, chunking=chunking))

        if topic == "code":
            lines = self.code_text.splitlines()
            max_lines = chunking.max_chunk_size if chunking else len(lines)
            sliced = "\n".join(lines[:max_lines])
            return [
                type("Chunk", (), {
                    "topic": "code",
                    "content": f"SLICE_LINES={max_lines}\n{sliced}",
                    "metadata": {"path": (filters or {}).get("path", "unknown")},
                    "to_context_block": lambda self=None: f"[CODE]\nSLICE_LINES={max_lines}\n{sliced}",
                })()
            ]

        return [
            type("Chunk", (), {
                "topic": topic,
                "content": f"stub {topic} context",
                "metadata": {},
                "to_context_block": lambda self=None, t=topic: f"[{t.upper()}]\nstub {t} context",
            })()
        ]

    def format_context(self, topic: str, filters: dict[str, Any] | None = None, k: int = 5, chunking: ChunkingConfig | None = None) -> str:
        chunks = self.query(topic, filters, k, chunking=chunking)
        return "\n\n".join(chunk.to_context_block() for chunk in chunks)
