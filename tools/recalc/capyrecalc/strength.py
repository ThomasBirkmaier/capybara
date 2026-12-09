"""Strength figures: performed sets, tonnage, weekly series (docs/interchange/export-v1.md,
export-v2.md › "Weekly series")."""

from __future__ import annotations

import math
from datetime import timedelta
from math import floor
from statistics import mean, median

from . import rpe as rpe_table
from .export import Export, local_day, parse_date, rows

HARD_SET_RPE = 7.0
DELOAD_SHARE = 0.6
TRUE_MEDIAN_RULES_VERSION = 3
# From this rulesVersion on a main lift's focus "best" is the running estimate's highest state (#745).
ESTIMATE_BEST_RULES_VERSION = 6
WORKING_KINDS = ("main_lift", "variation", "accessory")
# The weekly series rounds its suggested weights to this step unless the exercise has its own.
SERIES_WEIGHT_STEP_KG = 0.5


SLOPE_LIMIT = 0.25


def curve_slopes(export: Export, source: dict | None = None) -> dict[str, float]:
    """Lift id → slope in force of every personal load curve the export states
    (`profile.loadCurves`, #734): as written (three decimals), held inside ±0.25. Empty for an
    export from before: everything then reads the table. `source` is one of the two files (each
    carries the curves of its own run); default the context file."""
    profile = (source if source is not None else export.any).get("profile", {})
    records = profile.get("loadCurves") or []
    return {record["exerciseId"]: min(max(record["slope"], -SLOPE_LIMIT), SLOPE_LIMIT)
            for record in records if record.get("personal")}


def slope_variants(export: Export) -> list[dict[str, float]]:
    """The slope sets a stored value may have been computed with: the context file's, the history
    file's (written by an earlier run, so its curves may differ a little) and the plain table
    (everything from before #734)."""
    variants = [curve_slopes(export, export.context or {}), curve_slopes(export, export.history or {}), {}]
    unique: list[dict[str, float]] = []
    for variant in variants:
        if variant not in unique:
            unique.append(variant)
    return unique


def slope_for(exercise_id: str | None, export: Export, slopes: dict[str, float]) -> float:
    """The slope `exercise_id` reads: a main lift's own, a variation's base lift's, else 0."""
    exercise = export.exercises.get(exercise_id) or {}
    lift = exercise_id if exercise.get("kind") == "main_lift" else exercise.get("baseExerciseId")
    return slopes.get(lift, 0.0)


def performed_exercise_id(slot: dict) -> str | None:
    """A slot belongs to the exercise that was actually done."""
    return slot.get("loggedExerciseId") or slot.get("exerciseId")


def is_performed(logged: dict, exercise: dict | None) -> bool:
    """export-v1.md: a set counts as done when its measure is above 0."""
    if exercise is None:
        return not logged.get("skipped")
    if exercise.get("load") == "loaded":
        return (logged.get("weightKg") or 0) > 0
    if exercise.get("target") == "time":
        return (logged.get("durationSeconds") or 0) > 0
    return (logged.get("reps") or 0) > 0


def tonnage(day: dict, export: Export) -> float:
    """Σ reps × weight over the performed sets of `loaded` exercises."""
    exercises = export.exercises
    columns = export.columns("loggedSets")
    total = 0.0
    for slot in day.get("exercises", []):
        exercise = exercises.get(performed_exercise_id(slot))
        if exercise is None or exercise.get("load") != "loaded":
            continue
        for logged in rows(slot.get("log"), columns):
            if not logged.get("skipped"):
                total += (logged.get("reps") or 0) * (logged.get("weightKg") or 0)
    return total


def working_one_rep_max(exercise_id: str, block: dict, day: dict, export: Export) -> float | None:
    """The 1RM a day's plan was built against: the value the block froze when it was created,
    else the 1RM history. A closed block only looks back; a running one takes the oldest value
    when none is older than the day."""
    exercises = export.exercises

    def resolve(values: dict) -> float | None:
        if exercise_id in values:
            return values[exercise_id]
        exercise = exercises.get(exercise_id) or {}
        base, factor = exercise.get("baseExerciseId"), exercise.get("oneRepMaxFactor") or 0
        if base in exercises and factor > 0 and base in values:
            return values[base] * factor
        return None

    frozen = resolve(block.get("plannedOneRepMaxes") or {})
    if frozen is not None:
        return frozen
    history = export.one_rep_max_history
    moment = parse_date(day["date"])
    snapshot = None
    for candidate in history:
        effective = parse_date(candidate["effectiveDate"])
        if effective.replace(hour=0, minute=0, second=0, microsecond=0) > moment:
            continue
        if snapshot is None or effective >= parse_date(snapshot["effectiveDate"]):
            snapshot = candidate
    if snapshot is None and history and block.get("status") != "closed":
        snapshot = min(history, key=lambda candidate: parse_date(candidate["effectiveDate"]))
    if snapshot is None:
        return None
    return resolve({value["exerciseId"]: value["kg"] for value in snapshot["values"]})


def planned_weight(row: dict, working: float | None, step: float, slope: float = 0.0) -> float:
    """What the app takes as the weight of a planned set: the weight it suggests from the
    day's 1RM, reps and RPE (under the lift's load curve), rounded to the weight step. Only a set
    it can suggest nothing for (no 1RM, no reps or no RPE) counts with the weight written into
    the plan."""
    reps, target = row.get("reps") or 0, row.get("rpe") or 0
    if working and working > 0 and reps > 0 and target > 0:
        suggested = working * rpe_table.curve_percent(reps, target, slope) / 100.0
        if suggested > 0:
            # Halves round away from zero, as in the app.
            return floor(suggested / step + 0.5) * step if step > 0 else suggested
    return row.get("weightKg") or 0


def _top_planned_rpe(planned: list[dict], working: float | None, step: float, slope: float = 0.0) -> float | None:
    """RPE of the planned top set: the first one with the highest planned weight."""
    if not planned:
        return None
    weights = [planned_weight(row, working, step, slope) for row in planned]
    top = planned[weights.index(max(weights))]
    return top.get("rpe") or None


def _top_logged_rpe(performed: list[dict]) -> float | None:
    """RPE of the first set at the day's top weight (the "first working set")."""
    if not performed:
        return None
    top_weight = max(row.get("weightKg") or 0 for row in performed)
    top = next(row for row in performed if (row.get("weightKg") or 0) == top_weight)
    return top.get("rpe") or None


def weekly_lift_rows(export: Export, slopes: dict[str, float] | None = None) -> dict[tuple[str, str], dict]:
    """One row per main lift and cycle, keyed by (exerciseId, cycleId). `slopes`: the load curves
    to read the sets with (default the context file's)."""
    exercises = export.exercises
    planned_columns = export.columns("plannedSets")
    logged_columns = export.columns("loggedSets")
    lifts = [exercise["id"] for exercise in exercises.values()
             if exercise["kind"] == "main_lift" and exercise["load"] == "loaded"
             and exercise["target"] == "reps"]
    true_median = export.weekly_series.get("rulesVersion", TRUE_MEDIAN_RULES_VERSION) >= TRUE_MEDIAN_RULES_VERSION
    slopes = curve_slopes(export) if slopes is None else slopes
    result: dict[tuple[str, str], dict] = {}
    for block in export.blocks:
        if block.get("holdsFreeRides"):
            continue
        block_rows: dict[str, list[dict]] = {lift: [] for lift in lifts}
        for cycle in block.get("cycles", []):
            dates = sorted(day["date"] for day in cycle.get("days", []))
            for lift in lifts:
                best = None
                hard = planned_hard = 0
                first_rpes, planned_rpes = [], []
                seen = False
                for day in cycle.get("days", []):
                    day_planned, day_performed = [], []
                    for slot in day.get("exercises", []):
                        if performed_exercise_id(slot) != lift:
                            continue
                        seen = True
                        planned = rows(slot.get("plan"), planned_columns)
                        day_planned += planned
                        planned_hard += sum(1 for row in planned if (row.get("rpe") or 0) >= HARD_SET_RPE)
                        for logged in rows(slot.get("log"), logged_columns):
                            if logged.get("skipped"):
                                continue
                            day_performed.append(logged)
                            effective = logged.get("rpe")
                            if not effective and planned:
                                # An extra set beyond the plan counts with the last planned set (#919).
                                index = min(logged["setIndex"], len(planned) - 1)
                                effective = planned[index].get("rpe")
                            if (effective or 0) >= HARD_SET_RPE:
                                hard += 1
                            if rpe_table.is_reliable(logged.get("reps"), logged.get("rpe")):
                                estimate = rpe_table.estimated_one_rep_max(
                                    logged["weightKg"], logged["reps"], logged["rpe"],
                                    slope=slopes.get(lift, 0.0))
                                if estimate is not None and (best is None or estimate > best):
                                    best = estimate
                    first = _top_logged_rpe(day_performed)
                    if first is not None:
                        first_rpes.append(first)
                    step = exercises[lift].get("weightStepKg") or SERIES_WEIGHT_STEP_KG
                    top = _top_planned_rpe(day_planned, working_one_rep_max(lift, block, day, export), step,
                                           slopes.get(lift, 0.0))
                    if top is not None:
                        planned_rpes.append(top)
                if not seen:
                    continue
                row = {
                    "weekStart": dates[0] if dates else None,
                    "blockId": block["id"], "cycleId": cycle["id"],
                    "cycleName": cycle.get("name", ""), "flagged": bool(cycle.get("deload")),
                    "e1rmKg": best, "hardSets": hard, "plannedHardSets": planned_hard,
                    "firstSetRpe": mean(first_rpes) if first_rpes else None,
                    "plannedRpe": mean(planned_rpes) if planned_rpes else None,
                }
                block_rows[lift].append(row)
                result[(lift, cycle["id"])] = row
        _mark_deloads(block, block_rows, planned_columns, true_median)
    return result


def planned_hard_sets(cycle: dict, planned_columns: list[str]) -> int:
    """Planned sets from RPE 7 of all exercises of the week."""
    return sum(1 for day in cycle.get("days", []) for slot in day.get("exercises", [])
               for row in rows(slot.get("plan"), planned_columns)
               if (row.get("rpe") or 0) >= HARD_SET_RPE)


def _mark_deloads(block: dict, block_rows: dict[str, list[dict]], planned_columns: list[str],
                  true_median: bool = True) -> None:
    """A flagged week is a deload. A week without the flag is one when its name says so or
    its planned hard sets are below 60 % of the median of the block's weeks. Weeks without
    any planned hard set say nothing about volume: they are left out of the median and are
    never a deload by volume."""
    volumes = {cycle["id"]: planned_hard_sets(cycle, planned_columns) for cycle in block.get("cycles", [])}
    planned = sorted(volume for volume in volumes.values() if volume > 0)
    middle = 0
    if planned:
        # Up to rulesVersion 2 the app took the upper of the two middle weeks (issue #667).
        middle = median(planned) if true_median else planned[len(planned) // 2]
    for lift_rows in block_rows.values():
        for row in lift_rows:
            volume = volumes[row["cycleId"]]
            by_name = "deload" in row["cycleName"].lower()
            by_volume = 0 < volume < DELOAD_SHARE * middle
            row["deload"] = 1 if row["flagged"] or by_name or by_volume else 0


def projected_one_rep_max_support(export: Export, window_hours: float = 36.0) -> list[dict]:
    """For every 1RM that became `projected`: the best estimate any reliable set of that
    exercise logged up to `window_hours` before gives today. A projection far above it is no
    longer backed by the log (the set was edited or removed after the 1RM was accepted).
    A projection was accepted under the curve in force then, which no file keeps: the support is
    the best under whichever of `slope_variants` comes closest to it."""
    exercises = export.exercises
    columns = export.columns("loggedSets")
    variants = slope_variants(export)
    sets_by_exercise: dict[str, list[tuple[float, list[float]]]] = {}
    for block in export.blocks:
        for cycle in block.get("cycles", []):
            for day in cycle.get("days", []):
                base = day.get("startedAt") or day.get("logTimeBase") or day.get("date")
                start = parse_date(base).timestamp()
                for slot in day.get("exercises", []):
                    exercise_id = performed_exercise_id(slot)
                    for logged in rows(slot.get("log"), columns):
                        if logged.get("skipped") or not rpe_table.is_reliable(logged.get("reps"), logged.get("rpe")):
                            continue
                        estimates = [rpe_table.estimated_one_rep_max(
                            logged["weightKg"], logged["reps"], logged["rpe"],
                            slope=slope_for(exercise_id, export, slopes)) for slopes in variants]
                        if None not in estimates:
                            moment = start + (logged.get("t") or 0)
                            sets_by_exercise.setdefault(exercise_id, []).append((moment, estimates))
    findings = []
    previous: dict[str, tuple[float, str]] = {}
    for snapshot in export.one_rep_max_history:
        moment = parse_date(snapshot["effectiveDate"]).timestamp()
        for value in snapshot["values"]:
            before = previous.get(value["exerciseId"])
            changed = before is None or before != (value["kg"], value["source"])
            previous[value["exerciseId"]] = (value["kg"], value["source"])
            if value["source"] != "projected" or not changed:
                continue
            nearby = [estimates for at, estimates in sets_by_exercise.get(value["exerciseId"], [])
                      if moment - window_hours * 3600 <= at <= moment + 3600]
            bests = [max(estimates[index] for estimates in nearby) for index in range(len(variants))] if nearby else []
            findings.append({
                "exerciseId": value["exerciseId"],
                "name": exercises.get(value["exerciseId"], {}).get("name", "?"),
                "effectiveDate": snapshot["effectiveDate"], "kg": value["kg"],
                "bestSupportingKg": min(bests, key=lambda best: abs(best - value["kg"])) if bests else None,
            })
    return findings


# --------------------------------------------------------------------------- focus (#658)

FOCUS_WINDOW_DAYS = 42


def lift_day_estimates(export: Export, lift: str, series_rows: dict[tuple[str, str], dict]) -> list[tuple]:
    """calculation-rules.md › "Focus": the e1RM of each calendar day from the performed, reliable sets
    of the main lift itself (also when it was logged as the substitute) on completed days. A day
    whose sessions all lie in deload weeks (the rule of the weekly series) is left out. Returns
    (start of the day, e1RM) pairs, oldest first; `series_rows` is `weekly_lift_rows(export)`."""
    logged_columns = export.columns("loggedSets")
    slope = curve_slopes(export).get(lift, 0.0)
    days: dict[str, dict] = {}
    for block in export.blocks:
        for cycle in block.get("cycles", []):
            for day in cycle.get("days", []):
                if day.get("status") != "completed":
                    continue
                performed = [logged for slot in day.get("exercises", []) if performed_exercise_id(slot) == lift
                             for logged in rows(slot.get("log"), logged_columns) if not logged.get("skipped")]
                if not performed:
                    continue
                key = day["date"][:10]
                entry = days.setdefault(key, {"start": parse_date(day["date"]).replace(
                    hour=0, minute=0, second=0, microsecond=0), "best": None, "deload": []})
                row = series_rows.get((lift, cycle["id"]))
                entry["deload"].append(bool(row and row.get("deload")))
                for logged in performed:
                    if not rpe_table.is_reliable(logged.get("reps"), logged.get("rpe")):
                        continue
                    estimate = rpe_table.estimated_one_rep_max(
                        logged["weightKg"], logged["reps"], logged["rpe"], slope=slope)
                    if estimate is not None and (entry["best"] is None or estimate > entry["best"]):
                        entry["best"] = estimate
    return [(entry["start"], entry["best"]) for _, entry in sorted(days.items())
            if entry["best"] is not None and not all(entry["deload"])]


def focus_now_and_best(samples: list[tuple], now) -> tuple:
    """"Now" is the highest value of the last 42 days (the earliest of equal ones), else the newest
    value with `recent` false; "best" the highest at all. Returns (now, recent, best), each value a
    (date, value) pair or None."""
    past = [sample for sample in samples if sample[0] <= now]
    window = now - timedelta(days=FOCUS_WINDOW_DAYS)
    recent = [sample for sample in past if sample[0] >= window]

    def highest(values):
        return min(values, key=lambda sample: (-sample[1], sample[0])) if values else None
    current = highest(recent) or (max(past, key=lambda sample: sample[0]) if past else None)
    return current, bool(recent), highest(past)


# --------------------------------------------------------------------------- running estimate (#708)

ESTIMATE_MIN_RPE = 6.0
ESTIMATE_MAX_REPS = 12
ESTIMATE_MAX_REPS_TO_FAILURE = 15.0
ESTIMATE_BASE_ERROR = 0.02
ESTIMATE_ERROR_PER_REP_IN_RESERVE = 0.01
ESTIMATE_ERROR_PER_EXTRA_REP = 0.004
ESTIMATE_ERROR_PER_LATER_GROUP = 0.015
ESTIMATE_MAX_COUNTED_GROUPS = 2
ESTIMATE_DRIFT_PER_DAY = 0.004
ESTIMATE_BAND_DEVIATIONS = 1.28
ESTIMATE_SUPPORT_WINDOW_DAYS = 42


def _usable_for_estimate(weight, reps, rpe) -> bool:
    return bool(weight and weight > 0 and reps and 1 <= reps <= ESTIMATE_MAX_REPS
                and rpe is not None and ESTIMATE_MIN_RPE <= rpe <= rpe_table.MAX_RPE
                and reps + (rpe_table.MAX_RPE - rpe) <= ESTIMATE_MAX_REPS_TO_FAILURE)


def lift_measurements(export: Export, lift: str) -> list[tuple]:
    """calculation-rules.md › "Running 1RM estimate": the measurements of a main lift. Per calendar
    day the performed sets of the lift on completed days, in the order day, slot, set. Sets in a
    row with the same weight and reps are one group, measured once by its first set with a usable
    rating. Returns (day, weight, reps, rpe, measured groups before it that day), oldest first."""
    logged_columns = export.columns("loggedSets")
    days: dict = {}
    for block in export.blocks:
        for cycle in block.get("cycles", []):
            for day in cycle.get("days", []):
                if day.get("status") != "completed":
                    continue
                for position, slot in enumerate(day.get("exercises", [])):
                    if performed_exercise_id(slot) != lift:
                        continue
                    for logged in rows(slot.get("log"), logged_columns):
                        if logged.get("skipped"):
                            continue
                        key = (day["date"], position, logged.get("setIndex") or 0)
                        days.setdefault(local_day(day["date"]), []).append((key, logged))
    result = []
    for day in sorted(days):
        groups = 0
        group = None
        measured = False
        for _, logged in sorted(days[day], key=lambda entry: entry[0]):
            shape = (logged.get("weightKg") or 0, logged.get("reps") or 0)
            if shape != group:
                group = shape
                measured = False
            rpe = logged.get("rpe")
            if measured or rpe is None or not _usable_for_estimate(shape[0], shape[1], rpe):
                continue
            measured = True
            result.append((day, shape[0], shape[1], rpe, groups))
            groups += 1
    return result


def _measurement_error(reps: int, rpe: float, group: int) -> float:
    return (ESTIMATE_BASE_ERROR + ESTIMATE_ERROR_PER_REP_IN_RESERVE * (rpe_table.MAX_RPE - rpe)
            + ESTIMATE_ERROR_PER_EXTRA_REP * (reps - 1)
            + ESTIMATE_ERROR_PER_LATER_GROUP * min(group, ESTIMATE_MAX_COUNTED_GROUPS))


def estimate_states(measurements: list[tuple], slope: float = 0.0) -> list[tuple]:
    """The estimate after every measured day: (day, kg, relative deviation). A filter in the
    logarithm: every measurement pulls the estimate by its weight, and between two days the
    variance grows by the drift per day. `slope` is the lift's load curve (#734)."""
    states: list[tuple] = []
    mean = variance = None
    last = None
    for day, weight, reps, rpe, group in measurements:
        value = math.log(rpe_table.estimated_one_rep_max(weight, reps, rpe, slope=slope))
        noise = _measurement_error(reps, rpe, group) ** 2
        if mean is None:
            mean, variance = value, noise
        else:
            if day != last:
                variance += (day - last).days * ESTIMATE_DRIFT_PER_DAY ** 2
            gain = variance / (variance + noise)
            mean += gain * (value - mean)
            variance *= 1 - gain
        if states and states[-1][0] == day:
            states.pop()
        states.append((day, math.exp(mean), math.sqrt(variance)))
        last = day
    return states


def estimate_best(states: list[tuple], today) -> tuple | None:
    """calculation-rules.md › "Running 1RM estimate" › "Highest level" (#745): the highest estimate
    among the states on or before `today` (the earliest of equal ones), as (day, kg); None
    without a state."""
    past = [state for state in states if state[0] <= today]
    if not past:
        return None
    day, kilograms, _ = min(past, key=lambda state: (-state[1], state[0]))
    return day, kilograms


def estimate_now(states: list[tuple], today) -> dict | None:
    """The estimate as of `today`: the last state on or before it, its spread grown by the days
    since; `band` is ±kg (80 %), `sessions` the measured days of the last 42 days."""
    past = [state for state in states if state[0] <= today]
    if not past:
        return None
    day, kilograms, deviation = past[-1]
    grown = math.sqrt(deviation ** 2 + (today - day).days * ESTIMATE_DRIFT_PER_DAY ** 2)
    window = today - timedelta(days=ESTIMATE_SUPPORT_WINDOW_DAYS)
    return {"kg": kilograms, "band": kilograms * grown * ESTIMATE_BAND_DEVIATIONS,
            "sessions": sum(1 for state in past if state[0] > window), "day": day}
