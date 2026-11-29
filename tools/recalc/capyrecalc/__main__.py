"""Command line: python3 tools/recalc/recalc.py --export <folder> [--recordings <folder> …]"""

from __future__ import annotations

import argparse
import json
import sys

from . import checks, report
from .export import Export


def main(arguments: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="recalc",
        description="Recalculates the figures of a Capybara export independently of the app "
                    "and lists every value that differs.")
    parser.add_argument("--export", required=True,
                        help="the Claude exchange folder (or its Export/ subfolder)")
    parser.add_argument("--recordings", action="append", default=[],
                        help="folder with the original FIT, TCX or GPX files (Strava archive, "
                             "the exchange folder's FIT/); may be given several times")
    parser.add_argument("--report", help="write the full list of differences as Markdown to this file")
    parser.add_argument("--json", help="write the result as JSON to this file")
    parser.add_argument("--limit", type=int, default=12, help="differences printed per check (default 12)")
    options = parser.parse_args(arguments)

    export = Export.load(options.export)
    results, info = checks.run(export, options.recordings)
    summary = report.summary_lines(results, info, export)
    print("\n".join(summary))
    print("\n".join(report.detail_lines(results, options.limit)))
    if options.report:
        with open(options.report, "w", encoding="utf-8") as handle:
            handle.write("# Capybara recalculation\n\n" + "\n".join(f"- {line}" if line else "" for line in summary))
            handle.write("\n" + "\n".join(report.detail_lines(results)) + "\n")
    if options.json:
        with open(options.json, "w", encoding="utf-8") as handle:
            json.dump({"info": info, "checks": [vars(check) for check in results]}, handle,
                      indent=1, default=str, ensure_ascii=False)
    return 1 if any(check.deviations for check in results) else 0


if __name__ == "__main__":
    sys.exit(main())
