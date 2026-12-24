"""RPE table and 1RM estimate (docs/interchange/calculation-rules.md › "RPE table", "Personal
load curve").

One sequence of percentages: a set of `reps` at `RPE` sits at position `reps + (10 - RPE)`,
its reps to failure. A half RPE lies halfway between its two neighbours. Up to position 10
the values are the published Reactive Training Systems chart (Tuchscherer); from 11 on the
app continues in a straight line, which the published chart does not (`PUBLISHED_RTS`).
"""

from __future__ import annotations

import math

# Percent of the 1RM for 1, 2, 3 … reps to failure, as documented for the app.
TABLE = (100.0, 95.5, 92.2, 89.2, 86.3, 83.7, 81.1, 78.6, 76.2, 73.9, 71.6, 69.4, 67.2, 65.0, 62.8)
# The published chart, for comparison only (see issue #667).
PUBLISHED_RTS = (100.0, 95.5, 92.2, 89.2, 86.3, 83.7, 81.1, 78.6, 76.2, 73.9, 70.7, 68.0, 65.3, 62.6, 59.9)

MIN_RPE = 6.0
MAX_RPE = 10.0
RELIABLE_MIN_RPE = 7.0
RELIABLE_MAX_REPS = 8


def percent(reps: int, rpe: float, table=TABLE) -> float | None:
    """Share of the 1RM (0–100) that `reps` at `rpe` stands for. The RPE is held inside 6–10,
    and past its end the table keeps its last value."""
    if not reps or reps < 1:
        return None
    rpe = min(max(rpe, MIN_RPE), MAX_RPE)
    position = min(reps + (MAX_RPE - rpe), float(len(table))) - 1      # 0-based, may be fractional
    lower = int(position)
    upper = min(lower + 1, len(table) - 1)
    return table[lower] + (table[upper] - table[lower]) * (position - lower)


def reps_to_failure(reps: int, rpe: float, table=TABLE) -> float:
    """The position `percent` reads: reps + 10 − RPE with the RPE inside 6–10, held inside 1–15."""
    rpe = min(max(rpe, MIN_RPE), MAX_RPE)
    return min(max(reps + (MAX_RPE - rpe), 1.0), float(len(table)))


def curve_feature(reps: int, rpe: float) -> float:
    """(e − 1) / 10, what a personal load curve (#734) bends the table along."""
    return (reps_to_failure(reps, rpe) - 1) / 10


def curve_percent(reps: int, rpe: float, slope: float = 0.0, fatigue: float = 0.0, prior: int = 0) -> float | None:
    """Share of the 1RM (0–100) under the load curve with `slope` for a set after `prior` sets of the
    same exercise that day (#1091): the table × exp(slope × f − fatigue × prior)."""
    share = percent(reps, rpe)
    exponent = slope * curve_feature(reps, rpe) - fatigue * max(prior, 0)
    if share is None or not exponent:
        return share
    return share * math.exp(exponent)


def is_reliable(reps, rpe) -> bool:
    return bool(rpe) and rpe >= RELIABLE_MIN_RPE and bool(reps) and 1 <= reps <= RELIABLE_MAX_REPS


def estimated_one_rep_max(weight: float, reps: int, rpe: float, table=TABLE, slope: float = 0.0,
                          fatigue: float = 0.0, prior: int = 0) -> float | None:
    """weight ÷ share; `slope` and `fatigue` are the lift's load curve (0 = the table), `prior` the
    sets before (#1091; 0 = a fresh set)."""
    bent = slope or (fatigue and prior)
    share = curve_percent(reps, rpe, slope, fatigue, prior) if bent else percent(reps, rpe, table)
    if share is None or not weight or weight <= 0:
        return None
    return weight / (share / 100.0)
