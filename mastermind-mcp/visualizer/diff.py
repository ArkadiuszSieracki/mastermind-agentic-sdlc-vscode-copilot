from __future__ import annotations

import argparse
import webbrowser
from pathlib import Path

from .diff_view import diff_timelines
from .html_renderer import render_diff
from .timeline import load_timeline


def main() -> None:
    parser = argparse.ArgumentParser(description="Render side-by-side diff for two traces")
    parser.add_argument("trace_id_a", help="First trace id")
    parser.add_argument("trace_id_b", help="Second trace id")
    args = parser.parse_args()

    t1 = load_timeline(args.trace_id_a)
    t2 = load_timeline(args.trace_id_b)
    diff = diff_timelines(t1, t2)

    html = render_diff(diff)
    out_dir = Path(__file__).parent / "output"
    out_dir.mkdir(parents=True, exist_ok=True)
    out_file = out_dir / f"diff-{args.trace_id_a}-{args.trace_id_b}.html"
    out_file.write_text(html, encoding="utf-8")

    webbrowser.open(out_file.resolve().as_uri())
    print(f"Saved diff: {out_file}")


if __name__ == "__main__":
    main()
