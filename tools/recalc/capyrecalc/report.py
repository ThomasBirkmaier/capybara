"""Prints the result of a run as text or Markdown."""

from __future__ import annotations

from .checks import Check


def summary_lines(checks: list[Check], info: dict, export) -> list[str]:
    lines = [f"Export of {export.any.get('exportedAt')} (app {export.any.get('appVersion')}, "
             f"generation {export.any.get('generation')})",
             f"{info['recordingsMatched']} of {info['activities']} imported activities matched to a recording",
             ""]
    for check in checks:
        if check.skipped:
            status = f"skipped: {check.skipped}"
        elif check.deviations:
            status = f"{len(check.deviations)} of {check.compared} differ"
        else:
            status = f"all {check.compared} agree"
        lines.append(f"[{check.area}] {check.name}: {status}")
        for note in check.notes:
            lines.append(f"    note: {note}")
    return lines


def detail_lines(checks: list[Check], limit: int | None = None) -> list[str]:
    lines = []
    for check in checks:
        if not check.deviations:
            continue
        lines += ["", f"## {check.area}: {check.name}", "",
                  "| where | value | app | recalculated | note |", "|---|---|---|---|---|"]
        shown = check.deviations if limit is None else check.deviations[:limit]
        for deviation in shown:
            lines.append(f"| {deviation['where']} | {deviation['what']} | {deviation['app']} | "
                         f"{deviation['recalculated']} | {deviation['note']} |")
        if limit is not None and len(check.deviations) > limit:
            lines.append(f"| … {len(check.deviations) - limit} more | | | | |")
    return lines
