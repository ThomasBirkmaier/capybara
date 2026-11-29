"""Finds the recording of each imported activity and recalculates its figures."""

from __future__ import annotations

import os

from . import rides, threshold, tracks
from .export import Export, parse_date

EXTENSIONS = (".fit", ".fit.gz", ".tcx", ".tcx.gz", ".gpx", ".gpx.gz")
START_TOLERANCE_SECONDS = 3
HEART_RATE_HOLD_SECONDS = 5


def recording_files(folders: list[str]) -> list[str]:
    found = []
    for folder in folders:
        for root, _, names in os.walk(folder):
            for name in sorted(names):
                if name.lower().endswith(EXTENSIONS):
                    found.append(os.path.join(root, name))
    return found


def figures(series: tracks.Series) -> dict:
    """What the recalculation takes from one recording."""
    summary = series.summary
    power = series.power
    has_power = any(value is not None for value in power)
    power_filled = rides.filled(power)
    heart_filled = rides.filled(series.heart_rate)
    turning = [value for value in series.cadence if value]
    distance = [value for value in series.distance if value is not None]
    result = {
        "start": series.start,
        "seconds": series.seconds,
        "elapsedSeconds": summary.get("elapsed_seconds", series.seconds - 1),
        "movingSeconds": summary.get("timer_seconds"),
        # The file's own summary wins where it has one, like in the app's activity table.
        "avgPower": summary.get("avg_power", rides.mean(power)),
        "maxPower": summary.get("max_power", max((v for v in power if v is not None), default=None)),
        "avgHr": summary.get("avg_heart_rate", rides.mean(series.heart_rate)),
        "maxHr": summary.get("max_heart_rate", max((v for v in series.heart_rate if v is not None), default=None)),
        "avgCadence": summary.get("avg_cadence", rides.mean(turning)),
        "distanceKm": (summary["distance_m"] / 1000.0 if "distance_m" in summary
                       else (distance[-1] / 1000.0 if distance else None)),
        "kcal": summary.get("kcal"),
        "seriesAvgPower": rides.mean(power),
        "gapSeconds": sum(1 for value in power if value is None) if has_power else None,
    }
    if has_power:
        result.update({
            "np": rides.normalized_power(power_filled),          # gaps up to 10 s closed (rule since #652)
            "npGapsCut": rides.normalized_power(power),          # every gap cut out (before #652)
            "best5": rides.best_mean(power_filled, 300),
            "best20": rides.best_mean(power_filled, 1200),
            "best5GapsZero": rides.best_mean(power, 300),
            "best20GapsZero": rides.best_mean(power, 1200),
        })
    if any(value is not None for value in series.heart_rate):
        result["hr20"] = rides.best_mean(heart_filled, 1200)
        result["hr5s"] = rides.held_maximum(heart_filled, HEART_RATE_HOLD_SECONDS)
        if has_power:
            result["steady"] = threshold.counted(threshold.steady_segments(power_filled, heart_filled))
    return result


def match(export: Export, folders: list[str]) -> tuple[dict[str, dict], list[str]]:
    """Activity id → figures of its recording (matched by start time), and unreadable files."""
    by_start: dict[int, dict] = {}
    unreadable = []
    for path in recording_files(folders):
        try:
            series = tracks.read(path)
        except Exception:  # a broken file must not stop the whole run
            unreadable.append(path)
            continue
        if series is None:
            continue
        values = figures(series)
        values["file"] = os.path.basename(path)
        for start in {round(series.start), round(series.summary.get("start", series.start))}:
            by_start.setdefault(start, values)
    matched = {}
    for activity in export.activities:
        start = round(parse_date(activity["start"]).timestamp())
        for offset in range(-START_TOLERANCE_SECONDS, START_TOLERANCE_SECONDS + 1):
            if start + offset in by_start:
                matched[activity["id"]] = by_start[start + offset]
                break
    return matched, unreadable
