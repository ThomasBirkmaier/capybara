"""Ride figures from a per-second power and heart-rate series.

Formulas as commonly published (Coggan): normalized power is the fourth root of the mean
of the 30-second rolling average raised to the fourth power; a best effort is the highest
mean over a window; decoupling compares power per heartbeat of the first and second half.
"""

from __future__ import annotations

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
