"""Learned variation factors (docs/interchange/calculation-rules.md › "Learned factor of a
variation", issue #735).

Every day a variation has reliable sets measures its 1RM factor: the log of what those sets imply
(read with the base lift's curve) minus the log of the base lift's running estimate as it stood on
an earlier day. A small filter in the logarithm starts at the entered factor.
"""

from __future__ import annotations

import math

from . import rpe as rpe_table
from . import strength

PRIOR_DEVIATION = 0.08
DRIFT_PER_DAY = 0.002
MAXIMUM_BASE_AGE_DAYS = strength.ESTIMATE_SUPPORT_WINDOW_DAYS
MINIMUM_DAYS = 6
PROPOSAL_THRESHOLD = 0.03
FACTOR_STEP = 0.01
RELIABLE_MIN_RPE = 7.0
RELIABLE_MAX_REPS = 8


def day_readings(measurements: list[tuple], slope: float = 0.0, fatigue: float = 0.0) -> list[tuple]:
    """(day, log value, variance) per calendar day of the reliable `measurements`
    (`strength.lift_measurements`, read after their sets before with `fatigue`, #1091): the
    1 / error²-weighted mean of their logs, with the variance of the day's most precise set (its
    own error, without the day factor)."""
    by_day: dict = {}
    for entry in measurements:
        day, weight, reps, rpe, group, prior, _, _ = strength.measurement(entry)
        if rpe < RELIABLE_MIN_RPE or not 1 <= reps <= RELIABLE_MAX_REPS:
            continue
        value = math.log(rpe_table.estimated_one_rep_max(
            weight, reps, rpe, slope=slope, fatigue=fatigue, prior=prior))
        noise = strength._measurement_error(reps, rpe, group) ** 2
        by_day.setdefault(day, []).append((value, noise))
    result = []
    for day in sorted(by_day):
        sets = by_day[day]
        weights = sum(1 / noise for _, noise in sets)
        result.append((day, sum(value / noise for value, noise in sets) / weights,
                       min(noise for _, noise in sets)))
    return result


def learn(entered: float, days: list[tuple], base_states: list[tuple]) -> dict | None:
    """{"factor", "deviation", "days"} from the variation's `days` (`day_readings`) against the
    base lift's `base_states` (`strength.estimate_states`); None without a measured day."""
    if not entered or entered <= 0:
        return None
    mean = math.log(entered)
    variance = PRIOR_DEVIATION ** 2
    last = None
    measured = 0
    for day, value, day_variance in days:
        earlier = [state for state in base_states if state[0] < day]
        if not earlier:
            continue
        base_day, kilograms, deviation = earlier[-1]
        age = (day - base_day).days
        if age > MAXIMUM_BASE_AGE_DAYS:
            continue
        if last is not None:
            variance += (day - last).days * DRIFT_PER_DAY ** 2
        last = day
        noise = day_variance + deviation ** 2 + age * strength.ESTIMATE_DRIFT_PER_DAY ** 2
        gain = variance / (variance + noise)
        mean += gain * (value - math.log(kilograms) - mean)
        variance *= 1 - gain
        measured += 1
    if not measured:
        return None
    return {"factor": math.exp(mean), "deviation": math.sqrt(variance), "days": measured}


def rounded(factor: float) -> float:
    """To 0.01, halves away from zero like the app (Python's `round` takes halves to even)."""
    return math.floor(factor / FACTOR_STEP + 0.5) * FACTOR_STEP


def proposal(entered: float, learned: dict) -> float | None:
    """The proposed factor (to 0.01), or None while none is due."""
    if entered <= 0 or learned["days"] < MINIMUM_DAYS:
        return None
    distance = abs(math.log(learned["factor"] / entered))
    if distance <= PROPOSAL_THRESHOLD or distance <= learned["deviation"]:
        return None
    proposed = rounded(learned["factor"])
    if proposed <= 0 or abs(proposed - entered) <= 1e-9:
        return None
    return proposed


def is_learnable(exercise: dict, exercises: dict) -> bool:
    base = exercises.get(exercise.get("baseExerciseId")) or {}
    return (exercise.get("kind") == "variation" and exercise.get("load") == "loaded"
            and exercise.get("target") == "reps" and (exercise.get("oneRepMaxFactor") or 0) > 0
            and base.get("kind") == "main_lift")


def learned(export, slopes: dict[str, float], fatigues: dict[str, float] | None = None) -> dict[str, dict]:
    """Variation id → {"base", "entered", "factor", "deviation", "days", "proposed"} for every
    learnable variation with a measured day; `slopes` and `fatigues` are the curves in force
    (`strength.curve_slopes`, `strength.curve_fatigues`; default the export's)."""
    if fatigues is None:
        fatigues = strength.curve_fatigues(export)
    exercises = export.exercises
    states: dict[str, list[tuple]] = {}
    result = {}
    for variation_id, exercise in exercises.items():
        if not is_learnable(exercise, exercises):
            continue
        base = exercise["baseExerciseId"]
        slope = slopes.get(base, 0.0)
        fatigue = fatigues.get(base, strength.general_fatigue(export))
        if base not in states:
            states[base] = strength.estimate_states(
                strength.lift_measurements(export, base), slope=slope, fatigue=fatigue)
        days = day_readings(strength.lift_measurements(export, variation_id), slope=slope, fatigue=fatigue)
        entered = exercise["oneRepMaxFactor"]
        own = learn(entered, days, states[base])
        if own is None:
            continue
        result[variation_id] = {"base": base, "entered": entered, **own, "proposed": proposal(entered, own)}
    return result
