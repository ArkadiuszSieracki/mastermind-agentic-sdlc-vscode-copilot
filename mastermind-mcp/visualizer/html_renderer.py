from __future__ import annotations

import html
import json
from pathlib import Path
from typing import Any

from .timeline import Timeline


def render_timeline(timeline: Timeline) -> str:
    events_html = []
    details_html = []

    for idx, event in enumerate(timeline.events):
        event_id = f"event-{idx}"
        short_stage = html.escape(event.stage)
        timestamp = html.escape(event.timestamp)
        pretty = _pretty_json(event.data)
        events_html.append(
            f"<button class=\"event-button\" data-target=\"{event_id}\">"
            f"<span class=\"stage\">{short_stage}</span><span class=\"time\">{timestamp}</span>"
            "</button>"
        )
        details_html.append(
            f"<section id=\"{event_id}\" class=\"event-details\">"
            f"<h3>{short_stage}</h3>"
            f"<pre><code class=\"language-json\">{html.escape(pretty)}</code></pre>"
            "</section>"
        )

    body = (
        f"<h1>Timeline: {html.escape(timeline.trace_id)}</h1>"
        f"<p class=\"subtitle\">Skill: {html.escape(timeline.skill_name)} | Events: {len(timeline.events)}</p>"
        "<div class=\"layout\">"
        "<aside class=\"timeline-pane\">"
        "<h2>Stages</h2>"
        + "".join(events_html)
        + "</aside>"
        "<main class=\"details-pane\">"
        + "".join(details_html)
        + "</main>"
        "</div>"
    )
    return _wrap_html("Timeline Viewer", body)


def render_diff(diff: dict[str, Any]) -> str:
    rows = []
    differences = diff.get("differences", [])
    if not differences:
        rows.append("<div class=\"diff-empty\">No differences detected.</div>")

    for idx, item in enumerate(differences):
        stage = html.escape(str(item.get("stage", "unknown")))
        field = html.escape(str(item.get("field", "unknown")))
        left = html.escape(_pretty_json(item.get("a")))
        right = html.escape(_pretty_json(item.get("b")))
        rows.append(
            f"<details class=\"diff-item\" {'open' if idx == 0 else ''}>"
            f"<summary>{stage} :: {field}</summary>"
            "<div class=\"diff-grid\">"
            f"<div><h4>Trace A</h4><pre><code class=\"language-json\">{left}</code></pre></div>"
            f"<div><h4>Trace B</h4><pre><code class=\"language-json\">{right}</code></pre></div>"
            "</div>"
            "</details>"
        )

    same = bool(diff.get("same", False))
    status = "same" if same else "different"
    body = (
        "<h1>Timeline Diff</h1>"
        f"<p class=\"subtitle\">Result: <strong>{status}</strong></p>"
        "<section class=\"diff-list\">"
        + "".join(rows)
        + "</section>"
    )
    return _wrap_html("Timeline Diff", body)


def _wrap_html(title: str, body: str) -> str:
    css = _read_static("style.css")
    js = _read_static("script.js")
    return (
        "<!doctype html>"
        "<html lang=\"en\">"
        "<head>"
        "<meta charset=\"utf-8\">"
        "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
        f"<title>{html.escape(title)}</title>"
        f"<style>{css}</style>"
        "</head>"
        f"<body>{body}<script>{js}</script></body>"
        "</html>"
    )


def _read_static(file_name: str) -> str:
    path = Path(__file__).parent / "static" / file_name
    return path.read_text(encoding="utf-8")


def _pretty_json(value: Any) -> str:
    try:
        return json.dumps(value, indent=2, ensure_ascii=False, sort_keys=True)
    except TypeError:
        return str(value)
