"""Compares what the export states with what the recalculation gets."""

from __future__ import annotations

import math
from dataclasses import dataclass, field
from datetime import timedelta

from . import activities as activity_files
from . import load as load_rules
from . import curves, factors, rides, strength, threshold, tracks
from .export import Export, days_of, local_day, parse_date, rows
from .profile import PHYSIOLOGY_RULES_VERSION, Timeline


@dataclass
class Check:
    area: str
    name: str
    compared: int = 0
    deviations: list[dict] = field(default_factory=list)
    notes: list[str] = field(default_factory=list)
    skipped: str | None = None

    def compare(self, where: str, what: str, app, recalculated, tolerance: float = 0.0, note: str = "") -> bool:
        self.compared += 1
        if _close(app, recalculated, tolerance):
            return True
        self.deviations.append({"where": where, "what": what, "app": app,
                                "recalculated": _rounded(recalculated), "note": note})
        return False


def _rounded(value):
    return round(value, 3) if isinstance(value, float) else value


def _close(app, recalculated, tolerance: float) -> bool:
    if app is None or recalculated is None:
        return app is None and recalculated is None
    if isinstance(app, str) or isinstance(recalculated, str):
        return app == recalculated
    return abs(app - recalculated) <= tolerance + 1e-9


def _day_label(block: dict, day: dict) -> str:
    return f"{block['name']} · {day['date'][:10]}"


# --------------------------------------------------------------------------- strength

def check_performed_sets(export: Export) -> Check:
    check = Check("Strength", "set counts as done when its measure is above 0")
    exercises = export.exercises
    columns = export.columns("loggedSets")
    for block in export.blocks:
        for _, day in days_of(block):
            for slot in day.get("exercises", []):
                exercise = exercises.get(strength.performed_exercise_id(slot))
                if exercise is None:
                    continue
                for logged in rows(slot.get("log"), columns):
                    check.compare(f"{_day_label(block, day)} · {exercise['name']} set {logged['setIndex'] + 1}",
                                  "skipped", logged["skipped"],
                                  0 if strength.is_performed(logged, exercise) else 1)
    return check


def check_load_curves(export: Export) -> Check:
    """`profile.loadCurves` (#734): every main lift's curve learned again from its sets."""
    check = Check("Strength", "personal load curve of each main lift")
    stated = export.profile.get("loadCurves")
    if stated is None:
        check.skipped = "the export has no load curves (written before #734, or no rated sets yet)"
        return check
    names = {key: value.get("name", key) for key, value in export.exercises.items()}
    own = curves.learned(export)
    stated_by_id = {record["exerciseId"]: record for record in stated}
    for lift in sorted(set(own) | set(stated_by_id)):
        record, mine = stated_by_id.get(lift, {}), own.get(lift, {})
        where = names.get(lift, lift)
        check.compare(where, "slope", record.get("slope"), mine.get("slope"), 0.0005)
        check.compare(where, "deviation", record.get("deviation"), mine.get("deviation"), 0.0005)
        check.compare(where, "measuredDays", record.get("measuredDays"), mine.get("days"))
        if "fatigue" in record:
            # Since rulesVersion 11 (#1091) the curve also learns the fatigue per set.
            check.compare(where, "fatigue", record.get("fatigue"), mine.get("fatigue"), 0.0005)
            check.compare(where, "fatigueDeviation", record.get("fatigueDeviation"),
                          mine.get("fatigueDeviation"), 0.0005)
        personal = mine.get("days", 0) >= curves.MINIMUM_PERSONAL_DAYS if mine else None
        check.compare(where, "personal", record.get("personal"), personal)
    return check


def check_learned_factors(export: Export) -> Check:
    """`profile.learnedFactors` (#735): every variation's factor learned again from its sets
    against its base lift's running estimate, with the curves the export states."""
    check = Check("Strength", "learned factor of each variation")
    stated = export.profile.get("learnedFactors")
    if stated is None:
        check.skipped = "the export has no learned factors (written before #735, or no measured variation)"
        return check
    names = {key: value.get("name", key) for key, value in export.exercises.items()}
    own = factors.learned(export, strength.curve_slopes(export))
    stated_by_id = {record["exerciseId"]: record for record in stated}
    for variation in sorted(set(own) | set(stated_by_id)):
        record, mine = stated_by_id.get(variation, {}), own.get(variation, {})
        where = names.get(variation, variation)
        check.compare(where, "baseExerciseId", record.get("baseExerciseId"), mine.get("base"))
        check.compare(where, "entered", record.get("entered"), mine.get("entered"), 0.0005)
        check.compare(where, "factor", record.get("factor"), mine.get("factor"), 0.0005)
        check.compare(where, "deviation", record.get("deviation"), mine.get("deviation"), 0.0005)
        check.compare(where, "measuredDays", record.get("measuredDays"), mine.get("days"))
        check.compare(where, "proposed", record.get("proposed"), mine.get("proposed"), 0.0005)
    return check


def check_tonnage(export: Export) -> Check:
    check = Check("Strength", "tonnage per day")
    for block in export.blocks:
        for _, day in days_of(block):
            if day.get("type", "strength") != "strength":
                continue
            check.compare(_day_label(block, day), "tonnageKg", day.get("tonnageKg", 0),
                          strength.tonnage(day, export), 0.0015)
    return check


def check_weekly_lifts(export: Export) -> Check:
    check = Check("Strength", "weekly series of the main lifts (e1RM, hard sets, RPE, deload)")
    series = export.weekly_series
    if not series.get("lifts"):
        check.skipped = "the export has no weeklySeries"
        return check
    exercises = export.exercises
    blocks = {block["id"]: block for block in export.blocks}
    # Each file's rows were computed with the load curves of its own run (#734); a merged row
    # is checked against the reading that comes closest.
    readings = [strength.weekly_lift_rows(export, slopes) for slopes in strength.slope_variants(export)[:2]]
    mine = readings[0]
    seen = set()
    for lift, table in series["lifts"].items():
        name = exercises.get(lift, {}).get("name", lift)
        for row in rows(table, series["columns"]["lifts"]):
            key = (lift, row["cycleId"])
            seen.add(key)
            where = f"{name} · {blocks.get(row['blockId'], {}).get('name', '?')} · week of {row['weekStart'][:10]}"
            own = _closest(row, [reading.get(key) for reading in readings])
            if own is None:
                check.compare(where, "row", "present", "no row: lift neither planned nor done")
                continue
            check.compare(where, "weekStart", row["weekStart"], own["weekStart"])
            check.compare(where, "e1rmKg", row["e1rmKg"], own["e1rmKg"], 0.0015)
            check.compare(where, "hardSets", row["hardSets"], own["hardSets"])
            check.compare(where, "plannedHardSets", row["plannedHardSets"], own["plannedHardSets"])
            check.compare(where, "firstSetRpe", row["firstSetRpe"], own["firstSetRpe"], 0.0015)
            check.compare(where, "plannedRpe", row["plannedRpe"], own["plannedRpe"], 0.0015)
            check.compare(where, "deload", row["deload"], own["deload"])
    for key in sorted(set(mine) - seen):
        name = exercises.get(key[0], {}).get("name", key[0])
        check.compare(f"{name} · cycle {key[1]}", "row", "missing", "expected a row")
    return check


def _closest(row: dict, candidates: list[dict | None]) -> dict | None:
    """The candidate whose e1RM and planned RPE lie closest to `row`'s."""
    def distance(own: dict) -> float:
        total = 0.0
        for name in ("e1rmKg", "plannedRpe"):
            if row.get(name) is not None and own.get(name) is not None:
                total += abs(row[name] - own[name])
        return total
    present = [own for own in candidates if own is not None]
    return min(present, key=distance) if present else None


def check_current_one_rep_maxes(export: Export) -> Check:
    check = Check("Strength", "current 1RMs are the newest value of the history")
    if not export.context or not export.history:
        check.skipped = "needs both files"
        return check
    newest: dict[str, tuple] = {}
    for snapshot in export.one_rep_max_history:
        for value in snapshot["values"]:
            before = newest.get(value["exerciseId"])
            # `since` is the date of the snapshot that first carried this value.
            since = before[2] if before and before[:2] == (value["kg"], value["source"]) else snapshot["effectiveDate"]
            newest[value["exerciseId"]] = (value["kg"], value["source"], since)
    exercises = export.exercises
    for row in rows(export.context.get("oneRepMaxes"), export.columns("oneRepMaxes")):
        name = exercises.get(row["exerciseId"], {}).get("name", row["exerciseId"])
        own = newest.get(row["exerciseId"])
        check.compare(name, "kg", row["kg"], own[0] if own else None, 0.0015)
        check.compare(name, "source", row["source"], own[1] if own else None)
    return check


def check_projected_one_rep_maxes(export: Export) -> Check:
    check = Check("Data", "an accepted 1RM estimate is still backed by a logged set")
    for finding in strength.projected_one_rep_max_support(export):
        supported = finding["bestSupportingKg"]
        # The app rounds an accepted estimate to its weight step.
        check.compare(f"{finding['name']} · {finding['effectiveDate'][:16]}", "kg",
                      finding["kg"], supported, 1.25,
                      "best estimate from the sets logged in the 36 hours before")
    return check


# --------------------------------------------------------------------------- rides

def check_activity_table(export: Export, figures: dict[str, dict]) -> Check:
    check = Check("Rides", "imported activities against their recordings")
    if not figures:
        check.skipped = "no recordings given (--recordings)"
        return check
    tolerances = {"elapsedSeconds": 1.5, "movingSeconds": 1.5, "avgPower": 0.51, "maxPower": 0.51,
                  "avgHr": 0.51, "maxHr": 0.51, "avgCadence": 0.51, "distanceKm": 0.011, "kcal": 0.51}
    for activity in export.activities:
        own = figures.get(activity["id"])
        if own is None:
            continue
        where = f"{activity['start'][:10]} · {activity['name'] or activity['sport']} ({own['file']})"
        for key, tolerance in tolerances.items():
            if own.get(key) is None:
                continue  # the file has no such value; the app may hold one from activities.csv
            check.compare(where, key, activity.get(key), own[key], tolerance)
    return check


def _trained_rides(export: Export):
    for block in export.blocks:
        for _, day in days_of(block):
            result = (day.get("cycling") or {}).get("result")
            if day.get("type") == "cycling" and result:
                yield block, day, result


def check_trained_rides(export: Export, recordings: list[str]) -> Check:
    check = Check("Rides", "rides trained in Capybara against their FIT copy (NP, bests, decoupling, work values)")
    series_by_start = {}
    for path in activity_files.recording_files(recordings):
        try:
            series = tracks.read(path)
        except Exception:
            continue
        if series is not None:
            series_by_start[round(series.summary.get("start", series.start))] = series
    for block, day, result in _trained_rides(export):
        if result.get("source") != "trainer" or not result.get("startedAt"):
            continue
        start = round(parse_date(result["startedAt"]).timestamp())
        series = next((series_by_start[start + offset] for offset in range(-5, 6)
                       if start + offset in series_by_start), None)
        if series is None:
            continue
        where = f"{day['date'][:10]} · {day['cycling'].get('name', 'ride')}"
        power, heart = series.power, series.heart_rate
        tolerance = 0.6   # the FIT copy holds whole watts per second
        check.compare(where, "avgPower", result.get("avgPower"), rides.mean(power), tolerance)
        check.compare(where, "normalizedPower", result.get("normalizedPower"),
                      rides.normalized_power(rides.filled(power)), tolerance)
        check.compare(where, "maxPower", result.get("maxPower"),
                      max((v for v in power if v is not None), default=None), tolerance)
        check.compare(where, "kilojoules", result.get("kilojoules"), rides.kilojoules(power), 1.0)
        check.compare(where, "avgHeartRate", result.get("avgHeartRate"), rides.mean(heart), tolerance)
        for key, seconds in (("fiveSecondsWatts", 5), ("oneMinuteWatts", 60),
                             ("fiveMinutesWatts", 300), ("twentyMinutesWatts", 1200)):
            best = rides.best_mean(power, seconds)
            check.compare(where, f"bests.{key}", (result.get("bests") or {}).get(key),
                          None if best is None else round(best), 1.0)
        if result.get("work"):    # since #856, over the work seconds of the ridden targets
            intervals = rides.interval_indices(rides.ridden_power_midpoints(day["cycling"], result))
            work = rides.work_values(power, heart, series.cadence, result.get("segments") or [], intervals)
            for key, tolerance in (("power", 1.0), ("heartRate", 1.0), ("cadence", 1.0),
                                   ("wattsPerBeat", 0.01), ("heartRateRecovery", 1.5), ("cadenceFades", 0.0)):
                check.compare(where, f"work.{key}", result["work"].get(key), work[key], tolerance)
        if result.get("decouplingPercent") is not None:
            whole = rides.decoupling_percent(power, heart)
            candidates = {"whole ride": whole}
            segments = result.get("segments") or []
            if len(segments) >= 3:
                first = round(segments[0].get("actualSeconds") or 0)
                last = round(segments[-1].get("actualSeconds") or 0)
                candidates["without first and last segment"] = rides.decoupling_percent(
                    power, heart, first, series.seconds - last)
            matching = [name for name, value in candidates.items()
                        if value is not None and abs(value - result["decouplingPercent"]) <= 0.15]
            check.compared += 1
            if matching:
                check.notes.append(f"{where}: decoupling {result['decouplingPercent']} % over '{matching[0]}'")
            else:
                check.deviations.append({"where": where, "what": "decouplingPercent",
                                         "app": result["decouplingPercent"],
                                         "recalculated": {name: _rounded(value) for name, value in candidates.items()},
                                         "note": ""})
    if check.compared == 0:
        check.skipped = "no FIT copy of a trained ride given (--recordings <exchange folder>/FIT)"
    return check


def _monday(day):
    return day - timedelta(days=day.weekday())


def check_weekly_rides(export: Export) -> Check:
    check = Check("Rides", "weekly series of the rides trained in Capybara")
    series = export.weekly_series
    if not series.get("rides"):
        check.skipped = "the export has no weekly series of rides"
        return check
    cycles = {cycle["id"]: cycle for block in export.blocks for cycle in block.get("cycles", [])}
    free_ride_cycles = {cycle["id"] for block in export.blocks if block.get("holdsFreeRides")
                        for cycle in block.get("cycles", [])}
    for row in rows(series["rides"], series["columns"]["rides"]):
        cycle = cycles.get(row["cycleId"], {})
        days = cycle.get("days", [])
        if row["cycleId"] in free_ride_cycles:
            # The free-rides container counts per calendar week, Monday first (rulesVersion 12).
            monday = _monday(local_day(row["weekStart"]))
            days = [day for day in days if _monday(local_day(day["date"])) == monday]
        results = [day["cycling"]["result"] for day in days
                   if day.get("type") == "cycling" and day.get("status") == "completed"
                   and (day.get("cycling") or {}).get("result")]
        where = f"week of {row['weekStart'][:10]}"
        seconds = sum(result.get("durationSeconds") or 0 for result in results)
        work = [result["kilojoules"] for result in results if result.get("kilojoules") is not None]
        powered = [result for result in results if result.get("avgPower") is not None]
        time_weighted = None
        if powered:
            total = sum(result.get("durationSeconds") or 0 for result in powered)
            time_weighted = sum(result["avgPower"] * (result.get("durationSeconds") or 0)
                                for result in powered) / total if total else None
        check.compare(where, "rides", row["rides"], len(results))
        check.compare(where, "minutes", row["minutes"], seconds / 60.0, 0.51)
        check.compare(where, "kilojoules", row["kilojoules"], sum(work) if work else None, 0.51)
        check.compare(where, "avgPower", row["avgPower"], time_weighted, 0.51)
    return check


# --------------------------------------------------------------------------- load

def check_load(export: Export, figures: dict[str, dict], recordings_given: bool) -> list[Check]:
    sessions_check = Check("Load", "load of every session")
    profile_check = Check("Load", "FTP, max heart rate and LTHR of the ride's day")
    weeks_check = Check("Load", "weeks: sums, fitness, fatigue, form")
    blocks_check = Check("Load", "blocks: hours and load per week, best 5 and 20 min")
    exported = export.load_sessions
    if not exported:
        for check in (sessions_check, profile_check, weeks_check, blocks_check):
            check.skipped = "the export has no trainingLoad"
        return [sessions_check, profile_check, weeks_check, blocks_check]
    rules = {**load_rules.DEFAULT_RULES, **export.load_rules}

    ride_figures = []
    activities = {activity["id"]: activity for activity in export.activities}
    for activity_id, own in figures.items():
        activity = activities[activity_id]
        if activity["sport"] in load_rules.RIDE_SPORTS:
            ride_figures.append({**own, "start": parse_date(activity["start"]), "maxHr": activity.get("maxHr")})
    for activity in export.activities:
        if activity["id"] not in figures and activity["sport"] in load_rules.RIDE_SPORTS:
            ride_figures.append({"start": parse_date(activity["start"]), "maxHr": activity.get("maxHr")})
    trained_bests = {}
    for _, day, result in _trained_rides(export):
        bests = result.get("bests") or {}
        trained_bests[day["id"]] = {"best5": bests.get("fiveMinutesWatts"), "best20": bests.get("twentyMinutesWatts")}
        if result.get("startedAt"):
            ride_figures.append({"start": parse_date(result["startedAt"]), "best5": bests.get("fiveMinutesWatts"),
                                 "best20": bests.get("twentyMinutesWatts"), "maxHr": result.get("maxHeartRate")})
    timeline = Timeline(export, ride_figures)
    if timeline.legacy:
        profile_check.skipped = "export written before #631: no per-ride FTP in it"
        sessions_check.notes.append("export written before #631: imported rides use the FTP a ride was last "
                                    "started with before them, else today's profile")

    own_sessions = {session.id: session
                    for session in load_rules.all_sessions(export, timeline, figures if recordings_given else None)}
    by_id = {row["id"]: row for row in exported}
    labels = {}
    for block in export.blocks:
        for _, day in days_of(block):
            labels[day["id"]] = _day_label(block, day)
    for activity in export.activities:
        labels[activity["id"]] = f"{activity['start'][:10]} · {activity['name'] or activity['sport']}"

    older_rule = 0
    needs_recording = 0
    typed: list[str] = []
    for row in exported:
        where = f"{labels.get(row['id'], row['date'][:10])} ({row['kind']})"
        own = own_sessions.get(row["id"])
        if own is None:
            sessions_check.compare(where, "session", "counted", "no session by the documented rules")
            continue
        sessions_check.compare(where, "method", row["method"], own.method)
        if not own.detail.get("typed"):
            sessions_check.compare(where, "minutes", row["minutes"], own.minutes, 0.51)
        if own.load is None:
            needs_recording += 1
            continue
        tolerance = max(0.06, 0.003 * row["load"])
        if own.imported and own.method == "power":
            recording = figures.get(row["id"], {})
            if _close(row["load"], own.load, tolerance):
                sessions_check.compared += 1
            else:
                cut = recording.get("npGapsCut")
                older = None if cut is None else load_rules.intensity_load(own.seconds, cut, own.detail["ftp"])
                if older is not None and _close(row["load"], older, tolerance):
                    sessions_check.compared += 1
                    older_rule += 1
                else:
                    sessions_check.compare(where, "load", row["load"], own.load, tolerance,
                                           f"NP {_rounded(own.detail.get('np'))} W, FTP {own.detail.get('ftp')} W")
        elif own.detail.get("typed") and _close(
                row["load"], load_rules.session_rpe_load(own.detail["meanRpe"], own.detail["stopwatchSeconds"], rules),
                tolerance):
            sessions_check.compared += 1
            typed.append(f"{where}: {own.detail['performedSets']} sets in {round(own.detail['stopwatchSeconds'])} s, "
                         f"load {row['load']} instead of {round(own.load, 1)}")
        else:
            sessions_check.compare(where, "load", row["load"], own.load, tolerance, str(own.detail))
    if older_rule:
        sessions_check.notes.append(f"{older_rule} imported rides match only with NP over the seconds that have a "
                                    "value (every gap cut out), the rule before #652")
    if typed:
        sessions_check.notes.append(f"{len(typed)} strength days still count their stopwatch time although it only "
                                    "timed the typing (under 30 s per set), the rule before #667: " + "; ".join(typed))
    if needs_recording:
        sessions_check.notes.append(f"{needs_recording} imported rides with power not checked: their recordings "
                                    "were not given (--recordings)")
    for session_id in sorted(set(own_sessions) - set(by_id)):
        own = own_sessions[session_id]
        sessions_check.compare(f"{labels.get(session_id, session_id)} ({own.kind})", "session",
                               "not counted", "expected a session")

    if not timeline.legacy:
        for activity in export.activities:
            if activity["sport"] not in load_rules.RIDE_SPORTS or "ftpThen" not in activity:
                continue
            values = timeline.at(parse_date(activity["start"]))
            where = labels[activity["id"]]
            names = {"thresholdWatts": "threshold", "maxHeartRate": "maxHeartRate",
                     "thresholdHeartRate": "thresholdHeartRate"}
            profile_check.compare(where, "ftpThen", activity.get("ftpThen"), values.get("thresholdWatts"), 0.51)
            profile_check.compare(where, "maxHrThen", activity.get("maxHrThen"), values.get("maxHeartRate"), 0.51)
            profile_check.compare(where, "lthrThen", activity.get("lthrThen"), values.get("thresholdHeartRate"), 0.51)
            estimated = ",".join(names[key] for key in names if key in values["estimated"]) or None
            profile_check.compare(where, "estimatedThen", activity.get("estimatedThen"), estimated)
        if not recordings_given:
            profile_check.notes.append("estimates need the recordings (--recordings); without them every "
                                       "estimated value shows as a deviation")
        if not timeline.held_estimates:
            profile_check.notes.append("export written before rulesVersion 5 (#746): estimated FTP and MAP "
                                       "use only the 90 days up to the ride, the max heart rate only its "
                                       "calendar year")
        elif not timeline.held_lthr:
            profile_check.notes.append("export written before rulesVersion 8 (#756): the estimated LTHR "
                                       "uses only the hard rides of the 365 days up to the ride, unfaded")
        elif not timeline.physiology_limits:
            profile_check.notes.append("export written before rulesVersion 9 (#758): estimated FTP and MAP "
                                       "fade without a floor over 365 days, LTHR and max heart rate read "
                                       "730 days back, the max unfaded")

    # Weeks and blocks are derived from the app's own session loads, so that a deviation in a
    # single session does not show up again in every sum.
    today = local_day(export.any["exportedAt"])
    app_weeks = export.load_table("weeks")
    if not app_weeks:
        weeks_check.skipped = "the export has no week table"
    else:
        variants = {seeded: load_rules.weeks(exported, today, rules, seeded) for seeded in (True, False)}

        def misses(table):
            return sum(1 for row in app_weeks
                       if not _close(row["fitness"], table.get(local_day(row["week"]), {}).get("fitness"), 1.0))
        seeded = misses(variants[True]) <= misses(variants[False])
        if not seeded:
            weeks_check.notes.append("fitness and fatigue match a start at 0, the rule before #652 "
                                     "(now: mean daily load of the first 42 days)")
        table = variants[seeded]
        for row in app_weeks:
            own = table.get(local_day(row["week"]))
            where = f"week of {row['week'][:10]}"
            if own is None:
                weeks_check.compare(where, "row", "present", "no such week")
                continue
            for key in ("strength", "ride", "total"):
                weeks_check.compare(where, key, row[key], own[key], 0.75)
            for key in ("strengthSessions", "rideSessions"):
                weeks_check.compare(where, key, row[key], own[key])
            weeks_check.compare(where, "rideMinutes", row["rideMinutes"], own["rideMinutes"], 2.0)
            for key in ("fitness", "fatigue", "form"):
                weeks_check.compare(where, key, row[key], own[key], 1.0)

    app_blocks = export.load_table("blocks")
    if not app_blocks:
        blocks_check.skipped = "the export has no block table"
    else:
        bests = dict(trained_bests)
        for activity_id, own in figures.items():
            bests[activity_id] = {"best5": own.get("best5"), "best20": own.get("best20")}
        table = load_rules.block_rows(export, exported, bests)
        for row in app_blocks:
            own = table.get(row["blockId"])
            where = row["name"]
            if own is None:
                blocks_check.compare(where, "row", "present", "no such block")
                continue
            blocks_check.compare(where, "start", parse_date(row["start"]).isoformat(), own["start"].isoformat())
            blocks_check.compare(where, "end", parse_date(row["end"]).isoformat(), own["end"].isoformat())
            blocks_check.compare(where, "weeks", row["weeks"], own["weeks"], 0.051)
            blocks_check.compare(where, "rideHoursPerWeek", row["rideHoursPerWeek"], own["rideHoursPerWeek"], 0.06)
            blocks_check.compare(where, "rideLoadPerWeek", row["rideLoadPerWeek"], own["rideLoadPerWeek"], 0.75)
            blocks_check.compare(where, "strengthLoadPerWeek", row["strengthLoadPerWeek"], own["strengthLoadPerWeek"], 0.75)
            if recordings_given:
                blocks_check.compare(where, "best5minW", row["best5minW"], own["best5minW"], 0.75)
                blocks_check.compare(where, "best20minW", row["best20minW"], own["best20minW"], 0.75)
        if not recordings_given:
            blocks_check.notes.append("best 5 and 20 min not checked: needs the recordings (--recordings)")
        for block_id in sorted(set(table) - {row["blockId"] for row in app_blocks}):
            blocks_check.compare(table[block_id]["name"], "row", "missing", "expected a row")
    return [sessions_check, profile_check, weeks_check, blocks_check]


# --------------------------------------------------------------------------- focus (#658)

FOCUS_WEEKS = 12


def _bike_marks(export: Export, figures: dict[str, dict]) -> list[tuple] | None:
    """Every ride's best 20 minutes with the time it was ridden; None when an imported ride's
    figure needs its recording and it was not given."""
    marks = []
    for _, day, result in _trained_rides(export):
        if day.get("status") != "completed":
            continue
        best = (result.get("bests") or {}).get("twentyMinutesWatts")
        if best is not None:
            marks.append((parse_date(result.get("startedAt") or day["date"]), float(best)))
    for activity in export.activities:
        if activity["sport"] not in load_rules.RIDE_SPORTS:
            continue
        own = figures.get(activity["id"])
        if own is None:
            return None
        if own.get("best20") is not None:
            # The app keeps an activity's best in whole watts (review S6).
            marks.append((parse_date(activity["start"]), float(math.floor(own["best20"] + 0.5))))
    return marks


def _compare_ride_now(check: Check, entry: dict, ride_now: dict) -> None:
    """calculation-rules.md › "Focus" (#748): "now" of the bike from the running FTP estimate."""
    where = entry["name"]
    check.compare(where, "now", entry.get("now"), round(ride_now["watts"], 1), 0.051)
    check.compare(where, "nowBand", entry.get("nowBand"), round(ride_now["band"], 1), 0.051)
    check.compare(where, "nowSessions", entry.get("nowSessions"), ride_now["sessions"])
    stated = parse_date(entry["nowDate"]).timestamp() if entry.get("nowDate") else None
    check.compare(where, "nowDate", stated, ride_now["day"].timestamp(), 1)
    check.compare(where, "nowRecent", entry.get("nowRecent"), ride_now["recent"])


def _compare_standing(check: Check, entry: dict, samples: list[tuple], now, estimate: dict | None = None,
                      with_recent: bool = False, estimate_best: tuple | None = None,
                      ride_now: dict | None = None) -> None:
    current, recent, best = strength.focus_now_and_best(samples, now)
    where = entry["name"]
    if ride_now is not None:
        _compare_ride_now(check, entry, ride_now)
    elif estimate is not None:
        # calculation-rules.md › "Running 1RM estimate": "now" of a lift is the estimate.
        check.compare(where, "now", entry.get("now"), round(estimate["kg"], 1), 0.051)
        check.compare(where, "nowBand", entry.get("nowBand"), round(estimate["band"], 1), 0.051)
        check.compare(where, "nowSessions", entry.get("nowSessions"), estimate["sessions"])
        check.compare(where, "nowDate", (entry.get("nowDate") or "")[:10] or None, estimate["day"].isoformat())
        check.compare(where, "nowRecent", entry.get("nowRecent"), estimate["sessions"] > 0)
    else:
        check.compare(where, "now", entry.get("now"), round(current[1], 1) if current else None, 0.051)
        check.compare(where, "nowDate", (entry.get("nowDate") or "")[:10] or None,
                      current[0].date().isoformat() if current else None)
        check.compare(where, "nowRecent", entry.get("nowRecent"), recent if current else None)
    if with_recent:
        latest = current if recent else None
        check.compare(where, "recent", entry.get("recent"), round(latest[1], 1) if latest else None, 0.051)
        check.compare(where, "recentDate", (entry.get("recentDate") or "")[:10] or None,
                      latest[0].date().isoformat() if latest else None)
    if estimate_best is not None:
        # calculation-rules.md › "Focus" (#745): "best" of a lift is the estimate's highest state.
        check.compare(where, "best", entry.get("best"), round(estimate_best[1], 1), 0.051)
        check.compare(where, "bestDate", (entry.get("bestDate") or "")[:10] or None, estimate_best[0].isoformat())
        return
    check.compare(where, "best", entry.get("best"), round(best[1], 1) if best else None, 0.051)
    check.compare(where, "bestDate", (entry.get("bestDate") or "")[:10] or None,
                  best[0].date().isoformat() if best else None)


def check_focus(export: Export, figures: dict[str, dict], recordings_given: bool) -> list[Check]:
    standing_check = Check("Focus", "now and best of every main lift and the bike")
    weeks_check = Check("Focus", "the last 12 weeks: ride hours, rides, strength sessions")
    section = (export.context or {}).get("focus")
    if not section:
        for check in (standing_check, weeks_check):
            check.skipped = "the context file has no focus section (export written before #658)"
        return [standing_check, weeks_check]
    now = parse_date(export.context["exportedAt"])
    exercises = export.exercises
    series_rows = strength.weekly_lift_rows(export)
    bike = None if not recordings_given and any(
        activity["sport"] in load_rules.RIDE_SPORTS for activity in export.activities) else _bike_marks(export, figures)
    # Since #708 the standing carries `recent` and, for a lift with rated sets, the running estimate
    # as `now`. An export from before has neither key anywhere: its `now` follows the older rule.
    with_estimate = any("recent" in entry or "nowBand" in entry for entry in section.get("standing", []))
    if not with_estimate and section.get("standing"):
        standing_check.notes.append("export written before #708: \"now\" is the best of the last six weeks, "
                                    "not the running estimate")
    # Since rulesVersion 6 (#745) a lift's "best" is the running estimate's highest state.
    best_from_estimate = with_estimate and export.weekly_series.get(
        "rulesVersion", strength.ESTIMATE_BEST_RULES_VERSION) >= strength.ESTIMATE_BEST_RULES_VERSION
    if with_estimate and not best_from_estimate and section.get("standing"):
        standing_check.notes.append("export written before rulesVersion 6 (#745): \"best\" of a lift is the "
                                    "highest day value, not the estimate's highest state")
    # Since rulesVersion 7 (#748) the bike's "now" is the running FTP estimate's 20 minutes, while
    # the heart rate places it; recalculated from the exported segments as `check_threshold_estimate` does.
    ride_rule = with_estimate and export.weekly_series.get(
        "rulesVersion", threshold.FOCUS_NOW_RULES_VERSION) >= threshold.FOCUS_NOW_RULES_VERSION
    for entry in section.get("standing", []):
        lift = entry.get("exerciseId")
        if lift is None:
            ride_now = None
            if ride_rule:
                found, segments, _, _ = _threshold_recalculation(export)
                ride_now = threshold.focus_now(found, segments, export.exported_at)
                if ride_now is None:
                    # Without an estimate from the heart rate "now" is the old one, without a band.
                    standing_check.compare(entry["name"], "nowBand", entry.get("nowBand"), None)
            elif with_estimate:
                standing_check.notes.append("export written before rulesVersion 7 (#748): \"now\" of the bike is "
                                            "the best 20 minutes of six weeks, not the running FTP estimate")
            if bike is None:
                if ride_now is not None:
                    _compare_ride_now(standing_check, entry, ride_now)
                    standing_check.notes.append("the bike's recent and best (20-minute bests of imported rides) "
                                                "need the recordings (--recordings); not checked")
                    continue
                standing_check.notes.append("the bike's 20-minute bests of imported rides need the recordings "
                                            "(--recordings); not checked")
                continue
            _compare_standing(standing_check, entry, bike, now, with_recent=with_estimate, ride_now=ride_now)
            continue
        exercise = exercises.get(lift.lower()) or exercises.get(lift) or {}
        loaded = exercise.get("load") == "loaded" and exercise.get("target") == "reps"
        samples = strength.lift_day_estimates(export, exercise.get("id", lift), series_rows) if loaded else []
        estimate = None
        best = None
        if loaded and with_estimate:
            lift_id = exercise.get("id", lift)
            states = strength.estimate_states(
                strength.lift_measurements(export, lift_id),
                slope=strength.curve_slopes(export).get(lift_id, 0.0),
                fatigue=strength.fatigue_for(lift_id, export, strength.curve_fatigues(export)))
            estimate = strength.estimate_now(states, now.date())
            if best_from_estimate:
                best = strength.estimate_best(states, now.date())
        _compare_standing(standing_check, entry, samples, now, estimate, with_recent=with_estimate,
                          estimate_best=best)

    app_weeks = {local_day(row["week"]): row for row in export.load_table("weeks")}
    this_monday = now.date() - timedelta(days=now.date().weekday())
    expected = [this_monday - timedelta(weeks=back) for back in range(FOCUS_WEEKS - 1, -1, -1)]
    stated = section.get("weeks", [])
    weeks_check.compare("weeks", "count", len(stated), len(expected))
    for week, start in zip(stated, expected):
        where = f"week of {start.isoformat()}"
        weeks_check.compare(where, "start", week["start"][:10], start.isoformat())
        row = app_weeks.get(start, {})
        weeks_check.compare(where, "rideHours", week.get("rideHours"), (row.get("rideMinutes") or 0) / 60, 0.022)
        weeks_check.compare(where, "rides", week.get("rides"), row.get("rideSessions") or 0)
        weeks_check.compare(where, "strengthSessions", week.get("strengthSessions"), row.get("strengthSessions") or 0)
    return [standing_check, weeks_check]


def _threshold_recalculation(export: Export) -> tuple[dict | None, list[dict], int | None, bool]:
    """The running FTP estimate worked out again from `profile.thresholdEstimate`'s segments and
    floor: (estimate or None, the segments, the LTHR it is read at, whether that LTHR was learned
    from a hard ride and is therefore taken as stated)."""
    stated = export.profile.get("thresholdEstimate") or {}
    segments = [{**segment, "date": parse_date(segment["date"])} for segment in stated.get("segments", [])]
    heart_rate = threshold.threshold_heart_rate(export.profile)
    # #736: learned from a hard ride's 20 minutes, which the export doesn't carry.
    learned = stated.get("thresholdHeartRateSource") == "learned" and not export.profile.get("thresholdHeartRate")
    if learned:
        heart_rate = stated.get("thresholdHeartRate")
    rules_version = export.weekly_series.get("rulesVersion", PHYSIOLOGY_RULES_VERSION)
    found = (threshold.estimate(segments, stated.get("floorWatts"), heart_rate, export.exported_at, rules_version)
             if stated else None)
    return found, segments, heart_rate, learned


def check_threshold_estimate(export: Export, figures: dict[str, dict]) -> list[Check]:
    """`profile.thresholdEstimate` (#712): the line and the estimate from the exported segments, and
    the segments of the imported rides from their recordings."""
    estimate_check = Check("Profile", "running FTP estimate from the steady segments")
    segments_check = Check("Profile", "steady segments of the imported rides")
    stated = export.profile.get("thresholdEstimate")
    if not stated:
        for check in (estimate_check, segments_check):
            check.skipped = "the profile has no thresholdEstimate (export written before #712, or no rides)"
        return [estimate_check, segments_check]
    now = export.exported_at
    own, segments, heart_rate, learned = _threshold_recalculation(export)
    if learned:
        estimate_check.notes.append("the LTHR learned from a hard ride is taken as stated: the export has no "
                                    "20-minute heart rates of the rides")
    estimate_check.compare("estimate", "thresholdHeartRate", stated.get("thresholdHeartRate"), heart_rate)
    own = own or {}
    stated_carried = parse_date(stated["carriedFrom"]) if stated.get("carriedFrom") else None
    estimate_check.compare("estimate", "carriedFrom", stated_carried and stated_carried.timestamp(),
                           own.get("carriedFrom") and own["carriedFrom"].timestamp(), 1)
    # A whole watt of tolerance: the app rounds values worked out in another order, so one that
    # lands on a half may round the other way.
    for key, tolerance in (("watts", 1), ("low", 1), ("high", 1), ("heartRateWatts", 0.051),
                           ("heartRateBand", 0.051), ("rides", 0), ("aerobicHeartRate", 0), ("aerobicWatts", 1)):
        estimate_check.compare("estimate", key, stated.get(key), own.get(key), tolerance)
    estimate_check.notes.append("floorWatts and proposedWatts are taken as stated: they need the rides of "
                                "90 days and the stand of two weeks ago")

    first = now - timedelta(days=threshold.WINDOW_DAYS + threshold.LOOKBACK_DAYS)
    activities = {activity["id"]: activity for activity in export.activities}
    for activity_id, own_figures in figures.items():
        activity = activities[activity_id]
        start = parse_date(activity["start"])
        if activity["sport"] not in load_rules.RIDE_SPORTS or not first < start <= now:
            continue
        app = [segment for segment in segments if abs((segment["date"] - start).total_seconds()) < 1]
        recalculated = own_figures.get("steady", [])
        where = f"{activity['start'][:10]} {activity.get('name', '')}".strip()
        if not segments_check.compare(where, "segments", len(app), len(recalculated)):
            continue
        for index, (left, right) in enumerate(zip(app, recalculated), start=1):
            segments_check.compare(where, f"segment {index} seconds", left["seconds"], right["seconds"])
            segments_check.compare(where, f"segment {index} watts", left["watts"], right["watts"], 0.051)
            segments_check.compare(where, f"segment {index} heartRate", left["heartRate"], right["heartRate"], 0.051)
    if not figures:
        segments_check.skipped = "needs the recordings (--recordings)"
    return [estimate_check, segments_check]


def run(export: Export, recordings: list[str]) -> tuple[list[Check], dict]:
    figures, unreadable = activity_files.match(export, recordings) if recordings else ({}, [])
    checks = [
        check_performed_sets(export),
        check_tonnage(export),
        check_load_curves(export),
        check_learned_factors(export),
        check_weekly_lifts(export),
        check_current_one_rep_maxes(export),
        check_activity_table(export, figures),
        check_trained_rides(export, recordings),
        check_weekly_rides(export),
        *check_load(export, figures, bool(recordings)),
        check_projected_one_rep_maxes(export),
        *check_focus(export, figures, bool(recordings)),
        *check_threshold_estimate(export, figures),
    ]
    info = {"activities": len(export.activities), "recordingsMatched": len(figures),
            "unreadableRecordings": unreadable}
    return checks, info
