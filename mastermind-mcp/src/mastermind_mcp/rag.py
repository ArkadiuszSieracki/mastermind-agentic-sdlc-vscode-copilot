"""RAG (Retrieval-Augmented Generation) provider for Mastermind MCP.

Architecture
------------
MCP tools query RAG *before* calling the LLM.  RAG enriches the prompt with
project-specific context so the host model doesn't have to guess.

Supported topics
----------------
  "code"      – source code chunks (indexed by file path or module)
  "logs"      – error logs and stack traces
  "history"   – past bug diagnoses and fixes
  "docs"      – project / API documentation
  "plans"     – previously generated implementation plans
  "preflight" – previously applied preflight rule sets

Plugging in a real vector store
--------------------------------
Subclass RAGProvider and override query() / ingest().
The rest of the server stays unchanged.

    class ChromaRAG(RAGProvider):
        def query(self, topic, filters, k=5):
            return self._chroma_collection.query(...)

        def ingest(self, topic, content, metadata=None):
            self._chroma_collection.add(...)
"""

from __future__ import annotations

import hashlib
import json
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any


# ---------------------------------------------------------------------------
# Data model
# ---------------------------------------------------------------------------

@dataclass
class RAGChunk:
    topic: str
    content: str
    metadata: dict[str, Any] = field(default_factory=dict)

    def to_context_block(self) -> str:
        meta_str = ", ".join(f"{k}={v}" for k, v in self.metadata.items())
        header = f"[{self.topic.upper()}]" + (f" ({meta_str})" if meta_str else "")
        return f"{header}\n{self.content}"


@dataclass
class ChunkingConfig:
    max_chunk_size: int = 120        # lines per chunk
    overlap: int = 10                # overlapping lines between chunks
    strip_comments: bool = False


# ---------------------------------------------------------------------------
# Base provider
# ---------------------------------------------------------------------------

class RAGProvider:
    """
    In-memory RAG with keyword-based retrieval.

    For production replace with a vector-store backend (Chroma, Qdrant, etc.)
    by subclassing and overriding query() and ingest().
    """

    def __init__(self, persist_path: Path | None = None) -> None:
        self._store: list[RAGChunk] = []
        self._persist_path = persist_path
        if persist_path and persist_path.exists():
            self._load(persist_path)

    # ------------------------------------------------------------------
    # Public API
    # ------------------------------------------------------------------

    def ingest(
        self,
        topic: str,
        content: str,
        metadata: dict[str, Any] | None = None,
        chunking: ChunkingConfig | None = None,
    ) -> None:
        """Add content to the store with deterministic chunk metadata."""
        meta = dict(metadata or {})

        if topic == "code":
            cfg = chunking or ChunkingConfig()
            lines = content.splitlines()
            path = str(meta.get("path", ""))
            for chunk_text, start_line, end_line in self._split_lines_with_ranges(lines, cfg):
                chunk_meta = {
                    **meta,
                    "path": path,
                    "start_line": start_line,
                    "end_line": end_line,
                    "token_count": self._token_count(chunk_text),
                    "hash": self._hash_chunk(path, start_line, end_line, chunk_text),
                }
                self._store.append(RAGChunk(topic=topic, content=chunk_text, metadata=chunk_meta))
        else:
            chunk_meta = {
                **meta,
                "token_count": self._token_count(content),
                "hash": self._hash_chunk(str(meta.get("path", "")), 1, max(1, len(content.splitlines())), content),
            }
            self._store.append(RAGChunk(topic=topic, content=content, metadata=chunk_meta))

        if self._persist_path:
            self._save(self._persist_path)

    def ingest_file(self, path: str | Path, topic: str = "code", chunking: ChunkingConfig | None = None) -> None:
        """Read a file from disk, split into chunks, and ingest each chunk."""
        cfg = chunking or ChunkingConfig()
        file_path = Path(path)
        lines = file_path.read_text(encoding="utf-8", errors="replace").splitlines()
        chunks = self._split_lines(lines, cfg)
        for i, chunk in enumerate(chunks):
            self.ingest(
                topic=topic,
                content=chunk,
                metadata={"path": str(file_path), "chunk": i, "total": len(chunks)},
            )

    def query(
        self,
        topic: str,
        filters: dict[str, Any] | None = None,
        k: int = 5,
        chunking: ChunkingConfig | None = None,
    ) -> list[RAGChunk]:
        """
        Return up to k chunks matching the topic and optional keyword filters.

        filters:
          "keywords"  – list[str]: chunks must contain at least one keyword
          "path"      – str: exact or partial file path match
          "problem"   – str: free-text; chunks scored by word overlap
        """
        candidates = [c for c in self._store if c.topic == topic]

        # Per-skill chunking snapshot must affect retrieval slicing before sampling.
        if topic == "code" and chunking:
            candidates = self._requantize_code_chunks(candidates, chunking)

        if filters:
            path_filter = filters.get("path")
            if path_filter:
                candidates = [
                    c for c in candidates
                    if path_filter in c.metadata.get("path", "")
                ]

            keywords = filters.get("keywords") or []
            if isinstance(filters.get("problem"), str):
                keywords += re.findall(r"\w+", filters["problem"].lower())

            if keywords:
                kw_lower = [k.lower() for k in keywords]
                candidates = sorted(
                    candidates,
                    key=lambda c: sum(kw in c.content.lower() for kw in kw_lower),
                    reverse=True,
                )

        return candidates[:k]

    def format_context(
        self,
        topic: str,
        filters: dict[str, Any] | None = None,
        k: int = 5,
        chunking: ChunkingConfig | None = None,
    ) -> str:
        """Query and format results as a context block string."""
        chunks = self.query(topic, filters, k, chunking=chunking)
        if not chunks:
            return ""
        return "\n\n".join(c.to_context_block() for c in chunks)

    def query_with_snapshot(
        self,
        topic: str,
        filters: dict[str, Any] | None = None,
        k: int = 5,
        chunking: ChunkingConfig | None = None,
    ) -> tuple[str, list[dict[str, Any]]]:
        """Return formatted context and serialized chunk metadata for deterministic snapshots."""
        chunks = self.query(topic, filters, k, chunking=chunking)
        if not chunks:
            return "", []
        context = "\n\n".join(c.to_context_block() for c in chunks)
        serialized = [
            {
                "topic": c.topic,
                "content": c.content,
                "metadata": c.metadata,
            }
            for c in chunks
        ]
        return context, serialized

    def clear_topic(self, topic: str) -> None:
        self._store = [c for c in self._store if c.topic != topic]

    # ------------------------------------------------------------------
    # Persistence (simple JSONL)
    # ------------------------------------------------------------------

    def _save(self, path: Path) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("w", encoding="utf-8") as fh:
            for chunk in self._store:
                fh.write(json.dumps({
                    "topic": chunk.topic,
                    "content": chunk.content,
                    "metadata": chunk.metadata,
                }, ensure_ascii=False) + "\n")

    def _load(self, path: Path) -> None:
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.strip():
                d = json.loads(line)
                self._store.append(RAGChunk(**d))

    # ------------------------------------------------------------------
    # Chunking helpers
    # ------------------------------------------------------------------

    @staticmethod
    def _split_lines(lines: list[str], cfg: ChunkingConfig) -> list[str]:
        chunks: list[str] = []
        step = max(1, cfg.max_chunk_size - cfg.overlap)
        for start in range(0, len(lines), step):
            chunk_lines = lines[start: start + cfg.max_chunk_size]
            chunks.append("\n".join(chunk_lines))
        return chunks or [""]

    @staticmethod
    def _split_lines_with_ranges(
        lines: list[str],
        cfg: ChunkingConfig,
        base_start_line: int = 1,
    ) -> list[tuple[str, int, int]]:
        chunks: list[tuple[str, int, int]] = []
        step = max(1, cfg.max_chunk_size - cfg.overlap)
        for start_idx in range(0, len(lines), step):
            end_idx = min(len(lines), start_idx + cfg.max_chunk_size)
            chunk_lines = lines[start_idx:end_idx]
            start_line = base_start_line + start_idx
            end_line = base_start_line + end_idx - 1 if end_idx > start_idx else start_line
            chunks.append(("\n".join(chunk_lines), start_line, end_line))
        return chunks or [("", base_start_line, base_start_line)]

    @staticmethod
    def _token_count(text: str) -> int:
        return len(re.findall(r"\w+", text))

    @staticmethod
    def _hash_chunk(path: str, start_line: int, end_line: int, content: str) -> str:
        payload = f"{path}|{start_line}|{end_line}|{content}".encode("utf-8", errors="replace")
        return hashlib.sha256(payload).hexdigest()[:16]

    def _requantize_code_chunks(
        self,
        chunks: list[RAGChunk],
        chunking: ChunkingConfig,
    ) -> list[RAGChunk]:
        """Re-slice existing code chunks using a per-skill chunking snapshot."""
        out: list[RAGChunk] = []
        for chunk in chunks:
            lines = chunk.content.splitlines()
            base_start_line = int(chunk.metadata.get("start_line", 1))
            path = str(chunk.metadata.get("path", ""))
            for chunk_text, start_line, end_line in self._split_lines_with_ranges(
                lines, chunking, base_start_line=base_start_line
            ):
                meta = {
                    **chunk.metadata,
                    "path": path,
                    "start_line": start_line,
                    "end_line": end_line,
                    "token_count": self._token_count(chunk_text),
                    "hash": self._hash_chunk(path, start_line, end_line, chunk_text),
                }
                out.append(RAGChunk(topic=chunk.topic, content=chunk_text, metadata=meta))
        return out
