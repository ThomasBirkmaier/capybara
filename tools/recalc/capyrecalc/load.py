"""Training load of every session and the fitness, fatigue and form curves
(docs/interchange/export-v2.md › "Training load")."""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import date, datetime, timedelta

from . import profile as profile_rules
from .export import Export, days_of, local_day, parse_date, rows
from .strength import WORKING_KINDS, performed_exercise_id

INTENSITY_CAP = 1.5
MAX_STRENGTH_SECONDS = 4 * 3600
MIN_STOPWATCH_SECONDS_PER_SET = 30
RIDE_SPORTS = ("ride", "indoorRide")

DEFAULT_RULES = {"defaultRideRPE": 5, "defaultStrengthRPE": 7, "fallbackSecondsPerSet": 180,
                 "fatigueDays": 7, "fitnessDays": 42, "minutesPerLoadPoint": 6,
                 "thresholdHeartRateShare": 0.9}


@dataclass
class Session:
    id: str
    start: datetime
    kind: str               # strength | ride
    imported: bool
    seconds: float
    load: float | None      # None: needs the recording, which was not given
    method: str
    detail: dict = field(default_factory=dict)

    @property
    def minutes(self) -> float:
        return self.seconds / 60.0


def session_rpe_load(rpe: float, seconds: float, rules: dict) -> float:
    return rpe * (seconds / 60.0) / rules["minutesPerLoadPoint"]


def intensity_load(seconds: float, value: float, threshold: float) -> float:
    intensity = min(value / threshold, INTENSITY_CAP)
    return seconds / 3600.0 * intensity * intensity * 100.0


def strength_session(day: dict, export: Export, rules: dict, typed_rule: bool = True) -> Session | None:
    """A strength day that isn't skipped, with at least one performed set of a lift or an
    accessory (warm-up, mobility and rehab work count neither as sets nor with their RPE).

    `typed_rule`: a stopwatch time under 30 s per set only timed the typing, so the day counts
    like one without a stopwatch (since issue #667)."""
    if day.get("type", "strength") != "strength" or day.get("status") == "skipped":
        return None
    exercises = export.exercises
    columns = export.columns("loggedSets")
    performed = 0
    rated = []
    for slot in day.get("exercises", []):
        exercise = exercises.get(performed_exercise_id(slot))
        if exercise is None or exercise["kind"] not in WORKING_KINDS:
            continue
        for logged in rows(slot.get("log"), columns):
            if logged.get("skipped"):
                continue
            performed += 1
            if logged.get("rpe"):
                rated.append(logged["rpe"])
    if performed == 0:
        return None
    rpe = sum(rated) / len(rated) if rated else rules["defaultStrengthRPE"]
    stopwatch = day.get("durationSeconds") or 0
    least = performed * MIN_STOPWATCH_SECONDS_PER_SET if typed_rule else 0
    timed = stopwatch > 0 and stopwatch >= least
    seconds = min(stopwatch if timed else performed * rules["fallbackSecondsPerSet"], MAX_STRENGTH_SECONDS)
    start = parse_date(day.get("startedAt") or day["date"])
    return Session(day["id"], start, "strength", False, seconds,
                   session_rpe_load(rpe, seconds, rules), "sessionRPE",
                   {"meanRpe": rpe, "performedSets": performed, "stopwatchSeconds": stopwatch,
                    "typed": bool(stopwatch) and not timed})


def trained_ride_session(day: dict, timeline, rules: dict) -> Session | None:
    result = (day.get("cycling") or {}).get("result")
    if day.get("type") != "cycling" or day.get("status") != "completed" or not result:
        return None
    start = parse_date(result.get("startedAt") or day["date"])
    seconds = result.get("durationSeconds") or day.get("durationSeconds") or 0
    power = result.get("normalizedPower") or result.get("avgPower")
    started = profile_rules.started_with(result)
    values = timeline.at(start, started)
    threshold = started.get("thresholdWatts") or values.get("thresholdWatts")
    if power and threshold:
        return Session(day["id"], start, "ride", False, seconds,
                       intensity_load(seconds, power, threshold), "power",
                       {"np": power, "ftp": threshold})
    heart_rate = result.get("avgHeartRate")
    threshold_heart_rate = timeline.threshold_heart_rate(start, rules, started)
    if heart_rate and threshold_heart_rate:
        return Session(day["id"], start, "ride", False, seconds,
                       intensity_load(seconds, heart_rate, threshold_heart_rate), "heartRate",
                       {"thresholdHeartRate": threshold_heart_rate})
    rpe = result.get("rpe") or rules["defaultRideRPE"]
    return Session(day["id"], start, "ride", False, seconds,
                   session_rpe_load(rpe, seconds, rules), "sessionRPE", {"rpe": rpe})


def imported_ride_session(activity: dict, figures: dict | None, timeline, rules: dict) -> Session | None:
    """`figures` are the values recalculated from the activity's file, when it was given."""
    if activity.get("sport") not in RIDE_SPORTS:
        return None
    start = parse_date(activity["start"])
    seconds = activity.get("movingSeconds") or activity.get("elapsedSeconds") or 0
    values = timeline.at(start)
    threshold = values.get("thresholdWatts")
    if activity.get("avgPower") and threshold:
        power = (figures or {}).get("np") or ((figures or {}).get("avgPower") if figures else None)
        if figures is None:
            return Session(activity["id"], start, "ride", True, seconds, None, "power",
                           {"ftp": threshold, "needsRecording": True})
        power = power or activity["avgPower"]
        return Session(activity["id"], start, "ride", True, seconds,
                       intensity_load(seconds, power, threshold), "power",
                       {"np": power, "ftp": threshold})
    threshold_heart_rate = timeline.threshold_heart_rate(start, rules)
    if activity.get("avgHr") and threshold_heart_rate:
        return Session(activity["id"], start, "ride", True, seconds,
                       intensity_load(seconds, activity["avgHr"], threshold_heart_rate), "heartRate",
                       {"thresholdHeartRate": threshold_heart_rate})
    return Session(activity["id"], start, "ride", True, seconds,
                   session_rpe_load(rules["defaultRideRPE"], seconds, rules), "sessionRPE", {})


def similar_duration(first: float | None, second: float | None) -> bool:
    """Within 10 minutes or 20 % of the longer one; an unknown or empty length matches."""
    if not first or not second or first <= 0 or second <= 0:
        return True
    return abs(first - second) <= max(600, 0.2 * max(first, second))


def is_hand_logged_ride(day: dict) -> bool:
    """A ride ticked off by hand: ridden, its result entered without a recording (no segments)."""
    result = (day.get("cycling") or {}).get("result")
    return (day.get("type") == "cycling" and day.get("status") == "completed" and bool(result)
            and result.get("source") == "manual" and not result.get("segments"))


def covered_logs(export: Export) -> set[str]:
    """The rides logged by hand that an imported ride of the same day with a similar length
    already counts (issue #1116), each import for at most one log, oldest log first."""
    logs = []
    for block in export.blocks:
        for _, day in days_of(block):
            if is_hand_logged_ride(day):
                result = day["cycling"]["result"]
                logs.append((parse_date(result.get("startedAt") or day["date"]), str(day["id"]),
                             result.get("durationSeconds") or 0))
    if not logs:
        return set()
    free = [(parse_date(activity["start"]), activity.get("elapsedSeconds") or 0)
            for activity in export.activities if activity.get("sport") in RIDE_SPORTS]
    covered = set()
    for start, day_id, seconds in sorted(logs):
        candidates = [index for index, (other, other_seconds) in enumerate(free)
                      if other.date() == start.date() and similar_duration(other_seconds, seconds)]
        if not candidates:
            continue
        best = min(candidates, key=lambda index: abs(free[index][1] - seconds))
        covered.add(day_id)
        free.pop(best)
    return covered


def all_sessions(export: Export, timeline, figures_by_activity: dict[str, dict] | None = None) -> list[Session]:
    rules = {**DEFAULT_RULES, **export.load_rules}
    sessions = []
    # Issue #1116: a ride logged by hand whose recording was imported counts once, as the import.
    counted = covered_logs(export)
    for block in export.blocks:
        for _, day in days_of(block):
            if str(day.get("id")) in counted:
                continue
            session = strength_session(day, export, rules) or trained_ride_session(day, timeline, rules)
            if session:
                sessions.append(session)
    for activity in export.activities:
        figures = None if figures_by_activity is None else figures_by_activity.get(activity["id"])
        session = imported_ride_session(activity, figures, timeline, rules)
        if session:
            sessions.append(session)
    return sorted(sessions, key=lambda session: session.start)


def curves(daily: dict[date, float], today: date, rules: dict, seeded: bool) -> dict[date, tuple[float, float]]:
    """Fitness and fatigue after each day. A new day weighs 1/N.

    `seeded`: both start with the mean daily load of the first `fitnessDays` days (the rule
    since #652); otherwise at 0 (exports written before it)."""
    if not daily:
        return {}
    first = min(daily)
    fitness_days, fatigue_days = rules["fitnessDays"], rules["fatigueDays"]
    start = 0.0
    if seeded:
        start = sum(daily.get(first + timedelta(days=offset), 0.0)
                    for offset in range(fitness_days)) / fitness_days
    fitness = fatigue = start
    result = {}
    day = first
    while day <= today:
        load = daily.get(day, 0.0)
        fitness += (load - fitness) / fitness_days
        fatigue += (load - fatigue) / fatigue_days
        result[day] = (fitness, fatigue)
        day += timedelta(days=1)
    return result


# Sessions dated before this are typos and stay out of the curves (issue #891).
EARLIEST_DAY = date(1990, 1, 1)


def daily_loads(session_rows: list[dict]) -> dict[date, float]:
    daily: dict[date, float] = {}
    for row in session_rows:
        day = local_day(row["date"])
        if day < EARLIEST_DAY:
            continue
        daily[day] = daily.get(day, 0.0) + (row["load"] or 0.0)
    return daily


def weeks(session_rows: list[dict], today: date, rules: dict, seeded: bool) -> dict[date, dict]:
    """Week table from session rows (`date`, `kind`, `minutes`, `load`), keyed by Monday."""
    curve = curves(daily_loads(session_rows), today, rules, seeded)
    table: dict[date, dict] = {}
    for row in session_rows:
        day = local_day(row["date"])
        monday = day - timedelta(days=day.weekday())
        week = table.setdefault(monday, {"strength": 0.0, "ride": 0.0, "strengthSessions": 0,
                                         "rideSessions": 0, "rideMinutes": 0.0})
        week[row["kind"]] += row["load"] or 0.0
        week[row["kind"] + "Sessions"] += 1
        if row["kind"] == "ride":
            week["rideMinutes"] += row["minutes"]
    if curve:
        monday = min(curve) - timedelta(days=min(curve).weekday())
        while monday <= today:
            week = table.setdefault(monday, {"strength": 0.0, "ride": 0.0, "strengthSessions": 0,
                                             "rideSessions": 0, "rideMinutes": 0.0})
            last = min(monday + timedelta(days=6), today)
            fitness, fatigue = curve.get(last, (0.0, 0.0))
            week.update(total=week["strength"] + week["ride"], fitness=fitness, fatigue=fatigue,
                        form=fitness - fatigue)
            monday += timedelta(days=7)
    return table


def block_rows(export: Export, session_rows: list[dict], bests: dict[str, dict]) -> dict[str, dict]:
    """Per started training block: length, ride hours and loads per week, best 5 and 20 min.

    `bests` maps a session id to `{"best5": W, "best20": W}`."""
    exported = export.exported_at
    started = []
    for block in export.blocks:
        if block.get("holdsFreeRides") or block.get("status") == "planning":
            continue
        dates = sorted(parse_date(day["date"]) for _, day in days_of(block))
        if dates:
            started.append((block, dates))
    result = {}
    for block, dates in started:
        start = dates[0]
        last = dates[-1]
        # A block that has ended (closed, or left open when a later block began) ends after its
        # last trained or skipped day, so the days it never reached don't take in the next block.
        superseded = any(other_dates[0] > start for other, other_dates in started if other is not block)
        if superseded or block.get("status") == "closed":
            reached = [parse_date(day["date"]) for _, day in days_of(block) if day.get("status") != "planned"]
            last = max(reached) if reached else start
        end = min(last + timedelta(days=1), exported)
        length = max((end - start).total_seconds() / (7 * 86400.0), 1.0)
        inside = [row for row in session_rows if start <= parse_date(row["date"]) < end]
        ride = [row for row in inside if row["kind"] == "ride"]
        best5 = [bests[row["id"]]["best5"] for row in ride if bests.get(row["id"], {}).get("best5")]
        best20 = [bests[row["id"]]["best20"] for row in ride if bests.get(row["id"], {}).get("best20")]
        result[block["id"]] = {
            "name": block["name"], "start": start, "end": end, "weeks": length,
            "rideHoursPerWeek": sum(row["minutes"] for row in ride) / 60.0 / length,
            "rideLoadPerWeek": sum(row["load"] or 0 for row in ride) / length,
            "strengthLoadPerWeek": sum(row["load"] or 0 for row in inside if row["kind"] == "strength") / length,
            "best5minW": max(best5) if best5 else None,
            "best20minW": max(best20) if best20 else None,
            "ridesWithBests": len(best5),
        }
    return result
