"""Ride figures from a per-second power and heart-rate series.

Formulas as commonly published (Coggan): normalized power is the fourth root of the mean
of the 30-second rolling average raised to the fourth power; a best effort is the highest
mean over a window; decoupling compares power per heartbeat of the first and second half.
"""

from __future__ import annotations

import math

NP_WINDOW = 30
FILL_LIMIT = 10        # a gap of at most this many seconds repeats the last value
MIN_DECOUPLING_SECONDS = 120


def mean(values) -> float | None:
    present = [value for value in values if value is not None]
    return sum(present) / len(present) if present else None


def filled(values: list, limit: int = FILL_LIMIT) -> list:
    """Closes gaps of up to `limit` seconds with the value before them; longer gaps stay."""
    result = list(values)
    index, last = 0, None
    while index < len(result):
        if result[index] is not None:
            last = result[index]
            index += 1
            continue
        end = index
        while end < len(result) and result[end] is None:
            end += 1
        if last is not None and end < len(result) and end - index <= limit:
            for position in range(index, end):
                result[position] = last
        index = end
    return result


def normalized_power(values: list) -> float | None:
    """Over the seconds that have a value; the caller decides how gaps were treated before."""
    present = [value for value in values if value is not None]
    if len(present) < NP_WINDOW:
        return None
    window = sum(present[:NP_WINDOW])
    total = (window / NP_WINDOW) ** 4
    count = 1
    for index in range(NP_WINDOW, len(present)):
        window += present[index] - present[index - NP_WINDOW]
        total += (window / NP_WINDOW) ** 4
        count += 1
    return (total / count) ** 0.25


def best_mean(values: list, seconds: int) -> float | None:
    """Highest mean over `seconds` consecutive seconds; a gap counts as 0."""
    if len(values) < seconds:
        return None
    numbers = [value or 0 for value in values]
    window = sum(numbers[:seconds])
    best = window
    for index in range(seconds, len(numbers)):
        window += numbers[index] - numbers[index - seconds]
        best = max(best, window)
    return best / seconds


def held_maximum(values: list, seconds: int) -> float | None:
    """The highest value held for `seconds` in a row: the best minimum of a window without a
    gap. A single spike of a heart-rate strap does not count this way."""
    best = None
    run: list = []
    for value in values:
        if value is None:
            run = []
            continue
        run.append(value)
        if len(run) >= seconds:
            lowest = min(run[-seconds:])
            best = lowest if best is None else max(best, lowest)
    return best


def decoupling_percent(power: list, heart_rate: list, first: int = 0, end: int | None = None) -> float | None:
    """Pa:HR of the seconds `first..<end`, first half against second half, in percent."""
    end = len(power) if end is None else min(end, len(power), len(heart_rate))
    both = [index for index in range(first, end)
            if power[index] and heart_rate[index] is not None]      # pedaling seconds with a pulse
    if len(both) < MIN_DECOUPLING_SECONDS:
        return None
    half = len(both) // 2
    halves = []
    for part in (both[:half], both[half:]):
        watts = mean(power[index] for index in part)
        beats = mean(heart_rate[index] for index in part)
        if not watts or not beats:
            return None
        halves.append(watts / beats)
    return (halves[0] - halves[1]) / halves[0] * 100.0


def kilojoules(power: list) -> float:
    return sum(value for value in power if value is not None) / 1000.0


# Zones as printed in docs/interchange/export-v1.md and export-v2.md.
POWER_ZONE_LIMITS = (0.55, 0.75, 0.90, 1.05, 1.20)            # share of FTP, Z1 below the first
HEART_RATE_ZONE_LIMITS_MAX = (0.60, 0.70, 0.80, 0.90)          # share of max HR
HEART_RATE_ZONE_LIMITS_LTHR = (0.69, 0.84, 0.95, 1.06)         # share of LTHR (Coggan, #849)


def zone(value: float, reference: float, limits) -> int:
    """1-based zone of `value` against `reference`."""
    share = value / reference
    return 1 + sum(1 for limit in limits if share >= limit)


def seconds_in_zones(values: list, reference: float, limits) -> list[int]:
    counts = [0] * (len(limits) + 1)
    for value in values:
        if value is not None:
            counts[zone(value, reference, limits) - 1] += 1
    return counts


# Work values (calculation-rules.md › "Figures" › "Work values", since #856).

INTERVAL_SHARE_OF_HARDEST = 0.9
MIN_THIRD_SECONDS = 30
CADENCE_FADE_RPM = 5.0


def rounded_to_five(watts: float) -> int:
    """To the nearest 5 W, halves away from zero, at least 5 W (as the app rounds targets)."""
    return max(5, int(math.floor(watts / 5 + 0.5)) * 5)


def ridden_power_midpoints(cycling: dict, result: dict) -> list:
    """The middle of each segment's power target as ridden: the day's form for a ride written in
    watts, then the form changes from their segment on and the brake steps in their segment. Efforts
    moved by hand (`effortPercent`, with `percent` 0) are left out: they don't change which segments
    are intervals."""
    overall = (result.get("scaling") or {}).get("overallPercent") or 0
    from_template = cycling.get("templateId") is not None
    changes = result.get("formChanges") or []
    midpoints = []
    for index, segment in enumerate(cycling.get("segments") or []):
        power = segment.get("power")
        if not power or len(power) != 2:
            midpoints.append(None)
            continue
        low, high = power
        if overall and not from_template:
            factor = 1 + overall / 100
            low, high = rounded_to_five(low * factor), rounded_to_five(high * factor)
        factor = 1.0
        for change in changes:
            if change.get("watts") is None and change.get("segmentIndex", 0) <= index:
                factor *= 1 + (change.get("percent") or 0) / 100
        if factor != 1:
            low, high = rounded_to_five(low * factor), rounded_to_five(high * factor)
        brake = sum(change["watts"] for change in changes
                    if change.get("watts") is not None and change.get("segmentIndex") == index)
        if brake:
            low, high = max(0, low + brake), max(0, high + brake)
        midpoints.append((low + high) / 2)
    return midpoints


def interval_indices(midpoints: list) -> set:
    """Segments whose target reaches 90 % of the hardest one's; none when all of them do."""
    present = [value for value in midpoints if value is not None]
    hardest = max(present, default=0)
    if hardest <= 0:
        return set()
    chosen = {index for index, value in enumerate(midpoints)
              if (value or 0) >= hardest * INTERVAL_SHARE_OF_HARDEST}
    return set() if len(chosen) == len(midpoints) else chosen


def work_values(power: list, heart_rate: list, cadence: list, result_segments: list, intervals: set) -> dict:
    """`result.work` from a per-second series: the segments laid back to back by `actualSeconds`."""
    spans, start = [], 0
    for segment in result_segments:
        seconds = int(segment.get("actualSeconds") or 0)
        if seconds > 0:
            spans.append((segment.get("index"), start, start + seconds))
            start += seconds
    count = len(power)
    if intervals:
        ranges = [(min(first, count), min(end, count)) for index, first, end in spans if index in intervals]
    else:
        ranges = [(0, count)]
    work = [second for first, end in ranges for second in range(first, end)]

    def at(series: list, second: int):
        return series[second] if second < len(series) else None

    paired = [(at(power, second), at(heart_rate, second)) for second in work
              if at(power, second) and at(heart_rate, second) is not None]
    pedaling = [at(cadence, second) for second in work if at(cadence, second)]
    values = {
        "power": mean(at(power, second) for second in work),
        "heartRate": mean(at(heart_rate, second) for second in work),
        "cadence": mean(pedaling),
        "wattsPerBeat": None,
        "heartRateRecovery": None,
        "cadenceFades": None,
    }
    if len(paired) >= MIN_DECOUPLING_SECONDS:
        beats = sum(beat for _, beat in paired)
        values["wattsPerBeat"] = sum(watts for watts, _ in paired) / beats if beats else None
    drops = []
    for index, _, end in spans:
        if index not in intervals or end < 5 or end + 60 > len(heart_rate):
            continue
        at_end, later = mean(heart_rate[end - 5:end]), mean(heart_rate[end + 55:end + 60])
        if at_end is not None and later is not None:
            drops.append(at_end - later)
    values["heartRateRecovery"] = sum(drops) / len(drops) if drops else None
    third = len(pedaling) // 3
    if third >= MIN_THIRD_SECONDS:
        first_third, last_third = mean(pedaling[:third]), mean(pedaling[-third:])
        values["cadenceFades"] = True if first_third - last_third >= CADENCE_FADE_RPM else None
    return values
