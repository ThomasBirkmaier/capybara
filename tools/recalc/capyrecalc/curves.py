"""Personal load curve (docs/interchange/calculation-rules.md › "Personal load curve", issue #734,
and "Fatigue over the sets", #1091).

A lift's curve bends the RPE table by one number, its slope, and lowers it by its fatigue per set
before: the share of the 1RM of `reps` at `RPE` after n sets is the table's share ×
exp(slope × (e − 1) / 10 − fatigue × n), with e the reps to failure the table reads (reps + 10 −
RPE, RPE held inside 6–10, e inside 1–15). Slopes and fatigues are learned from the sets of the
athlete's main lifts with one Kalman filter in the logarithm (`learn`).
"""

from __future__ import annotations

import math

from . import rpe as rpe_table
from . import strength

MINIMUM_PERSONAL_DAYS = 20
MINIMUM_LEARNING_RPE = 7.0
ATHLETE_SLOPE_DEVIATION = 0.08
LIFT_SLOPE_DEVIATION = 0.04
# The fatigue per set before (#1091): start, shared spread and each lift's.
GENERAL_FATIGUE = 0.02
ATHLETE_FATIGUE_DEVIATION = 0.01
LIFT_FATIGUE_DEVIATION = 0.005


def learn(measurements: dict[str, list[tuple]]) -> dict[str, dict]:
    """The learned curve of each lift in `measurements` (lift id → `strength.lift_measurements`),
    all of one athlete: {"slope", "deviation", "fatigue", "fatigueDeviation", "days"}.

    State: the log 1RM of each lift, the shared slope, each lift's deviation, the shared fatigue,
    each lift's deviation; the slopes start at 0 with spreads 0.08 (shared) and 0.04 (each lift),
    the fatigue at 0.02 with 0.01 and 0.005. A measurement with RPE ≥ 7 reads
    log weight − log table share = log 1RM + (shared + own slope) × (e − 1) / 10 − (shared + own
    fatigue) × sets before, with the error of the running estimate; a measurement of a day rated per
    row teaches no fatigue (its sets before come off with the fatigue so far). Between two days the
    variance of every log 1RM grows by the drift per day. The first measurement of a lift sets its
    log 1RM given the rest so far. Order: day, lift id, then the measurement's order."""
    lifts = sorted(measurements, key=lambda lift: lift.upper())
    count = len(lifts)
    if not count:
        return {}
    size = 3 * count + 2
    shared = count
    shared_fatigue = 2 * count + 1
    state = [0.0] * size
    state[shared_fatigue] = GENERAL_FATIGUE
    cov = [[0.0] * size for _ in range(size)]
    cov[shared][shared] = ATHLETE_SLOPE_DEVIATION ** 2
    cov[shared_fatigue][shared_fatigue] = ATHLETE_FATIGUE_DEVIATION ** 2
    for index in range(count):
        cov[count + 1 + index][count + 1 + index] = LIFT_SLOPE_DEVIATION ** 2
        cov[shared_fatigue + 1 + index][shared_fatigue + 1 + index] = LIFT_FATIGUE_DEVIATION ** 2
    events = []
    days: list[set] = [set() for _ in lifts]
    for index, lift in enumerate(lifts):
        for order, entry in enumerate(measurements[lift]):
            day, weight, reps, rpe, group, prior, rated, day_count = strength.measurement(entry)
            if rpe < MINIMUM_LEARNING_RPE:
                continue
            events.append((day, index, order, weight, reps, rpe, group, prior, rated, day_count))
            days[index].add(day)
    events.sort(key=lambda event: event[:3])
    started: set = set()
    last = None
    for day, lift, _, weight, reps, rpe, group, prior, rated, day_count in events:
        if last is not None and day != last:
            step = (day - last).days * strength.ESTIMATE_DRIFT_PER_DAY ** 2
            for index in range(count):
                cov[index][index] += step
        last = day
        own_fatigue = shared_fatigue + 1 + lift
        reading = math.log(weight) - math.log(rpe_table.percent(reps, rpe) / 100.0)
        value = rpe_table.curve_feature(reps, rpe)
        noise = strength._measurement_error(reps, rpe, group, day_count) ** 2
        row = [0.0] * size
        row[lift] = 1.0
        row[shared] = value
        row[count + 1 + lift] = value
        if rated:
            row[shared_fatigue] = -prior
            row[own_fatigue] = -prior
        else:
            reading += (state[shared_fatigue] + state[own_fatigue]) * prior
        if lift not in started:
            started.add(lift)
            state[lift] = reading - sum(row[i] * state[i] for i in range(size) if i != lift)
            for i in range(size):
                cov[lift][i] = cov[i][lift] = 0.0
            cov[lift][lift] = noise
            continue
        spread = [sum(cov[i][j] * row[j] for j in range(size) if row[j]) for i in range(size)]
        predicted = sum(row[i] * state[i] for i in range(size))
        variance = noise + sum(row[i] * spread[i] for i in range(size))
        innovation = reading - predicted
        for i in range(size):
            state[i] += spread[i] / variance * innovation
        for i in range(size):
            gain = spread[i] / variance
            for j in range(size):
                cov[i][j] -= gain * spread[j]
        for i in range(size):
            for j in range(i + 1, size):
                cov[i][j] = cov[j][i] = (cov[i][j] + cov[j][i]) / 2
    result = {}
    for index, lift in enumerate(lifts):
        if not days[index]:
            continue
        own = count + 1 + index
        variance = cov[shared][shared] + cov[own][own] + 2 * cov[shared][own]
        fatigue = shared_fatigue + 1 + index
        fatigue_variance = (cov[shared_fatigue][shared_fatigue] + cov[fatigue][fatigue]
                            + 2 * cov[shared_fatigue][fatigue])
        result[lift] = {"slope": state[shared] + state[own], "deviation": math.sqrt(max(variance, 0.0)),
                        "fatigue": state[shared_fatigue] + state[fatigue],
                        "fatigueDeviation": math.sqrt(max(fatigue_variance, 0.0)),
                        "days": len(days[index])}
    return result


def main_lifts(export) -> list[str]:
    return [exercise["id"] for exercise in export.exercises.values() if exercise["kind"] == "main_lift"]


def learned(export) -> dict[str, dict]:
    """The curves the export's sets teach, for every main lift with measurements."""
    lifts = main_lifts(export)
    return learn({lift: values for lift in lifts if (values := strength.lift_measurements(export, lift))})
