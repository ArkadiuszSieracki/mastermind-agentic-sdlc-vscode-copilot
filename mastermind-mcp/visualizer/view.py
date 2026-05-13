from __future__ import annotations

import argparse
import webbrowser
from pathlib import Path

from .html_renderer import render_timeline
from .timeline import load_timeline


def main() -> None:
    parser = argparse.ArgumentParser(description="Render timeline HTML for one trace")
    parser.add_argument("trace_id", help="Trace id to visualize")
    args = parser.parse_args()

    timeline = load_timeline(args.trace_id)
    html = render_timeline(timeline)

    out_dir = Path(__file__).parent / "output"
    out_dir.mkdir(parents=True, exist_ok=True)
    out_file = out_dir / f"{args.trace_id}.html"
    out_file.write_text(html, encoding="utf-8")

    webbrowser.open(out_file.resolve().as_uri())
    print(f"Saved timeline: {out_file}")


if __name__ == "__main__":
    main()
