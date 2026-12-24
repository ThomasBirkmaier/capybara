"""Tests with made-up data only. Run: python3 -m unittest discover -s tools/recalc -t tools/recalc"""

from __future__ import annotations

import math
import struct
import unittest
from datetime import date, datetime, timedelta, timezone

from capyrecalc import checks, curves, factors, fitfile, load, rides, rpe, strength, threshold, tracks
from capyrecalc.export import Export
from capyrecalc.profile import Timeline

UTC = timezone.utc
RULES = dict(load.DEFAULT_RULES)


def stamp(day: int, hour: int = 10) -> str:
    return (datetime(2026, 1, 5, hour, tzinfo=UTC) + timedelta(days=day)).isoformat()


def strength_day(day_id: str, day: int, sets: list, **extra) -> dict:
    """`sets`: (reps, kg, rpe) logged on the squat, planned the same."""
    return {"id": day_id, "date": stamp(day, 0), "type": "strength", "status": "completed",
            "exercises": [{"exerciseId": "squat",
                           "plan": [[index, reps, rpe, None] for index, (reps, _, rpe) in enumerate(sets)],
                           "log": [[index, reps, kg, rpe, 0, index * 180] for index, (reps, kg, rpe) in enumerate(sets)]}],
            **extra}


def make_export(cycles: list[dict], **context) -> Export:
    return Export(context={
        "exportedAt": stamp(60), "columns": {
            "exercises": ["id", "name", "kind", "load", "target"],
            "plannedSets": ["setIndex", "reps", "rpe", "weightKg"],
            "loggedSets": ["setIndex", "reps", "weightKg", "rpe", "skipped", "t"],
            "activities": ["id", "start", "sport", "name", "movingSeconds", "elapsedSeconds", "avgPower",
                           "avgHr", "ftpThen"],
        },
        "exercises": [["squat", "Squat", "main_lift", "loaded", "reps"],
                      ["band", "Band work", "rehab", "bodyweight", "reps"]],
        "blocks": [{"id": "block", "name": "Block", "startDate": stamp(0, 0), "status": "active",
                    "plannedOneRepMaxes": {"squat": 130}, "cycles": cycles}],
        **context}, history=None)


class RPETable(unittest.TestCase):
    def test_positions_and_half_steps(self):
        self.assertEqual(rpe.percent(1, 10), 100.0)
        self.assertEqual(rpe.percent(5, 8), 81.1)                 # 7 reps to failure
        self.assertAlmostEqual(rpe.percent(8, 7.5), (71.6 + 73.9) / 2)
        self.assertEqual(rpe.percent(5, 4), rpe.percent(5, 6))    # RPE held at 6
        self.assertEqual(rpe.percent(20, 6), 62.8)                # past the table's end

    def test_estimate_needs_a_reliable_set(self):
        self.assertAlmostEqual(rpe.estimated_one_rep_max(100, 5, 8), 100 / 0.811)
        self.assertTrue(rpe.is_reliable(8, 7))
        self.assertFalse(rpe.is_reliable(9, 9))
        self.assertFalse(rpe.is_reliable(5, 6.5))


class LoadCurves(unittest.TestCase):
    """#734: the personal load curve and how it is learned."""

    PATTERNS = [[(1, 8), (5, 8)], [(3, 9), (6, 7)], [(2, 8), (8, 8)], [(1, 9), (4, 7)]]

    def sessions(self, one_rm: float, slope: float, days: int, rpe_shift: float = 0.0) -> list[tuple]:
        result = []
        for index in range(days):
            for group, (reps, target) in enumerate(self.PATTERNS[index % 4]):
                rating = target + rpe_shift
                weight = round(one_rm * rpe.curve_percent(reps, rating, slope) / 100 * 2) / 2
                result.append((date(2026, 1, 1) + timedelta(days=index * 3), weight, reps, rating, group))
        return result

    def test_the_curve_bends_the_table_and_keeps_the_single(self):
        self.assertEqual(rpe.curve_percent(5, 8, 0.0), rpe.percent(5, 8))
        self.assertEqual(rpe.curve_percent(1, 10, -0.1), 100.0)
        self.assertAlmostEqual(rpe.curve_percent(5, 8, -0.1), 81.1 * math.exp(-0.06))
        self.assertAlmostEqual(rpe.estimated_one_rep_max(80, 5, 8, slope=-0.1), 80 / (0.811 * math.exp(-0.06)))
        self.assertEqual(rpe.curve_percent(5, 5, -0.1), rpe.curve_percent(5, 6, -0.1))

    def test_fatigue_lowers_the_share_of_a_later_set(self):
        self.assertAlmostEqual(rpe.curve_percent(5, 8, 0.0, 0.02, 3), 81.1 * math.exp(-0.06))
        self.assertEqual(rpe.curve_percent(5, 8, 0.0, 0.02, 0), rpe.percent(5, 8))
        self.assertAlmostEqual(rpe.estimated_one_rep_max(80, 5, 8, fatigue=0.02, prior=2), 80 / (0.811 * math.exp(-0.04)))

    def straight_sets(self, one_rm: float, fatigue: float, days: int, rated: bool = True) -> list[tuple]:
        """Five sets of five at RPE 8 a day, each at what a fresh 1RM gives after the sets before."""
        result = []
        for index in range(days):
            day = date(2026, 1, 1) + timedelta(days=index * 3)
            top = [(day, round(one_rm * rpe.curve_percent(3, 8.5) / 100 * 2) / 2, 3, 8.5)]
            backs = [(day, round(one_rm * rpe.curve_percent(5, 8, 0.0, fatigue, prior) / 100 * 2) / 2, 5, 8)
                     for prior in range(1, 5)]
            for order, (when, weight, reps, rating) in enumerate(top + backs):
                result.append((when, weight, reps, rating, order, order, rated, 5))
        return result

    def test_learns_a_known_fatigue_only_from_days_rated_per_set(self):
        # The day's sets together weigh about as one, so it takes a while: after 80 days within 0.5 %.
        for truth in (0.0, 0.035):
            learned = curves.learn({"A": self.straight_sets(140, truth, 80), "B": self.straight_sets(100, truth, 80)})
            for lift in ("A", "B"):
                self.assertLess(abs(learned[lift]["fatigue"] - truth), 0.005, (truth, learned[lift]))
                self.assertLess(abs(learned[lift]["slope"]), 0.05)
        # Rows of an old record carry one rating for all their sets: they teach no fatigue.
        rows = curves.learn({"A": self.straight_sets(140, 0.04, 40, rated=False)})
        self.assertAlmostEqual(rows["A"]["fatigue"], 0.02, places=9)

    def test_learns_a_known_slope_and_counts_only_hard_sets(self):
        learned = curves.learn({"A": self.sessions(100, -0.1, 30), "B": self.sessions(150, -0.1, 30)})
        for lift in ("A", "B"):
            self.assertLess(abs(learned[lift]["slope"] + 0.1), 0.015)
            self.assertEqual(learned[lift]["days"], 30)
        flat = curves.learn({"A": self.sessions(120, 0.0, 30)})
        self.assertLess(abs(flat["A"]["slope"]), 0.005)
        easy = [entry for entry in self.sessions(100, -0.2, 30, rpe_shift=-2.5) if entry[3] < 7]
        self.assertEqual(curves.learn({"A": easy}), {})

    def test_the_weekly_row_reads_a_personal_curve(self):
        sets = [(5, 100, 8)]
        export = make_export([{"id": "c0", "name": "Week 0", "days": [strength_day("d0", 0, sets)]}])
        export.context["profile"] = {"loadCurves": [
            {"exerciseId": "squat", "slope": -0.1, "deviation": 0.02, "measuredDays": 30, "personal": True}]}
        row = strength.weekly_lift_rows(export)[("squat", "c0")]
        self.assertAlmostEqual(row["e1rmKg"], 100 / (0.811 * math.exp(-0.06)))
        export.context["profile"]["loadCurves"][0]["personal"] = False
        row = strength.weekly_lift_rows(export)[("squat", "c0")]
        self.assertAlmostEqual(row["e1rmKg"], 100 / 0.811)

    def test_slopes_are_held_inside_the_limit_and_read_per_file(self):
        export = make_export([{"id": "c0", "name": "Week 0", "days": [strength_day("d0", 0, [(5, 100, 8)])]}])
        export.context["profile"] = {"loadCurves": [
            {"exerciseId": "squat", "slope": 0.6, "deviation": 0.02, "measuredDays": 30, "personal": True}]}
        self.assertEqual(strength.curve_slopes(export), {"squat": 0.25})
        export.history = {"profile": {"loadCurves": [
            {"exerciseId": "squat", "slope": -0.08, "deviation": 0.02, "measuredDays": 25, "personal": True}]}}
        self.assertEqual(strength.slope_variants(export), [{"squat": 0.25}, {"squat": -0.08}, {}])


class RideFigures(unittest.TestCase):
    def test_short_gaps_are_filled_and_long_ones_stay(self):
        series = [100, None, None, 120] + [None] * 11 + [90]
        self.assertEqual(rides.filled(series), [100, 100, 100, 120] + [None] * 11 + [90])
        self.assertEqual(rides.filled([None, 5]), [None, 5])

    def test_normalized_power(self):
        self.assertAlmostEqual(rides.normalized_power([200] * 600), 200)
        self.assertIsNone(rides.normalized_power([200] * 29))
        uneven = [100] * 300 + [300] * 300
        self.assertGreater(rides.normalized_power(uneven), 200)

    def test_best_mean_counts_a_gap_as_zero(self):
        self.assertEqual(rides.best_mean([100, 200, 300, 100], 2), 250)
        self.assertEqual(rides.best_mean([300, None, 300], 2), 150)
        self.assertIsNone(rides.best_mean([100], 2))

    def test_held_maximum_ignores_a_spike(self):
        pulse = [150] * 10 + [190] + [160] * 5 + [None] + [170] * 4
        self.assertEqual(rides.held_maximum(pulse, 5), 160)
        self.assertIsNone(rides.held_maximum([150] * 4, 5))

    def test_work_values_over_the_ridden_intervals(self):
        # Written in watts at -4 %: 250 W → 240 W, the brake takes 10 W off the first interval,
        # a form change of +5 % from the second on; the easy parts stay below 90 %.
        cycling = {"segments": [{"power": [100, 120]}, {"power": [240, 260]}, {"power": [100, 120]},
                                {"power": [240, 260]}, {"power": [100, 120]}]}
        result = {"scaling": {"overallPercent": -4},
                  "formChanges": [{"segmentIndex": 3, "atSecond": 360, "percent": 5},
                                  {"segmentIndex": 1, "atSecond": 200, "percent": 0, "watts": -10}]}
        midpoints = rides.ridden_power_midpoints(cycling, result)
        self.assertEqual(midpoints[1], 230)
        self.assertEqual(midpoints[3], 252.5)
        intervals = rides.interval_indices(midpoints)
        self.assertEqual(intervals, {1, 3})
        # An effort turned down by hand stays the interval it was.
        by_hand = {"segmentIndex": 2, "atSecond": 330, "percent": 0, "effortPercent": -30, "effortSegments": [3]}
        self.assertEqual(rides.ridden_power_midpoints(
            cycling, {**result, "formChanges": [*result["formChanges"], by_hand]}), midpoints)
        # From a template the form is in the segments already.
        self.assertEqual(rides.ridden_power_midpoints({**cycling, "templateId": "t"}, {"scaling": {"overallPercent": 5}})[1],
                         250)
        segments = [{"index": index, "actualSeconds": seconds} for index, seconds in enumerate([120, 120, 60, 120, 120])]
        working = [120 <= second < 240 or 300 <= second < 420 for second in range(540)]
        power = [250 if busy else 110 for busy in working]
        pulse = [(150 if second < 300 else 155) if busy else (120 if second < 420 else 125)
                 for second, busy in enumerate(working)]
        cadence = [90 if busy else 85 for busy in working]
        work = rides.work_values(power, pulse, cadence, segments, intervals)
        self.assertEqual(work["power"], 250)
        self.assertEqual(work["heartRate"], 152.5)
        self.assertEqual(work["cadence"], 90)
        self.assertAlmostEqual(work["wattsPerBeat"], 60000 / 36600)
        self.assertEqual(work["heartRateRecovery"], 30)
        self.assertIsNone(work["cadenceFades"])
        self.assertEqual(rides.interval_indices([200, 200]), set())

    def test_decoupling(self):
        power = [200] * 400
        pulse = [140] * 200 + [147] * 200
        self.assertAlmostEqual(rides.decoupling_percent(power, pulse), (1 - 140 / 147) * 100)
        self.assertIsNone(rides.decoupling_percent([200] * 100, [140] * 100))


class FitFiles(unittest.TestCase):
    def test_reads_records_and_the_session_summary(self):
        def definition(local: int, number: int, fields: list[tuple[int, int, int]]) -> bytes:
            body = struct.pack("<BBBHB", 0x40 | local, 0, 0, number, len(fields))
            return body + b"".join(struct.pack("<BBB", *field) for field in fields)
        records = definition(0, 20, [(253, 4, 0x86), (7, 2, 0x84), (3, 1, 0x02)])
        for second in range(60):
            records += struct.pack("<BIHB", 0, 1_000_000_000 + second, 200 + second % 2, 140)
        records += definition(1, 18, [(253, 4, 0x86), (2, 4, 0x86), (20, 2, 0x84)])
        records += struct.pack("<BIIH", 1, 1_000_000_059, 1_000_000_000, 200)
        header = struct.pack("<BBHI4s", 12, 0x10, 100, len(records), b".FIT")
        series = tracks.from_fit(header + records + b"\x00\x00")
        self.assertEqual(series.seconds, 60)
        self.assertEqual(series.power[:2], [200, 201])
        self.assertEqual(series.heart_rate[10], 140)
        self.assertEqual(series.summary["avg_power"], 200)
        self.assertEqual(len(fitfile.parse(header + records + b"\x00\x00").records), 60)


class LearnedFactors(unittest.TestCase):
    """#735: a variation's factor learned from its own sets against the base lift's estimate."""

    PATTERNS = [[(3, 8), (5, 8)], [(2, 9), (6, 8)], [(4, 8.5)]]

    def sessions(self, one_rm: float, days: int, first_day: int) -> list[tuple]:
        return [(date(2026, 1, 1) + timedelta(days=first_day + index * 4),
                 one_rm * rpe.percent(reps, rating) / 100, reps, rating, group)
                for index in range(days)
                for group, (reps, rating) in enumerate(self.PATTERNS[index % 3])]

    def learn(self, entered: float, factor: float, days: int) -> dict:
        base = strength.estimate_states(self.sessions(150, 30, 0))
        return factors.learn(entered, factors.day_readings(self.sessions(150 * factor, days, 2)), base)

    def test_learns_a_wrong_factor_and_keeps_a_right_one(self):
        wrong = self.learn(0.80, 0.93, 10)
        self.assertLess(abs(wrong["factor"] - 0.93), 0.02)
        self.assertEqual(wrong["days"], 10)
        self.assertLess(abs(factors.proposal(0.80, wrong) - 0.93), 0.015)
        right = self.learn(0.85, 0.85, 12)
        self.assertLess(abs(right["factor"] - 0.85), 0.005)
        self.assertIsNone(factors.proposal(0.85, right))

    def test_thresholds_and_the_base_estimate(self):
        self.assertIsNone(factors.proposal(0.80, self.learn(0.80, 0.93, 5)))
        self.assertIsNone(factors.proposal(0.80, self.learn(0.80, 0.82, 20)))
        self.assertIsNone(factors.proposal(0.80, {"factor": 0.90, "deviation": 0.2, "days": 8}))
        base = strength.estimate_states(self.sessions(150, 5, 100))
        early = factors.day_readings(self.sessions(130, 6, 0))
        self.assertIsNone(factors.learn(0.85, early, base))
        late = factors.day_readings(self.sessions(130, 6, 200))
        self.assertIsNone(factors.learn(0.85, late, base))
        long_sets = [(date(2026, 1, 1), 90, 10, 8, 0), (date(2026, 1, 5), 90, 5, 6.5, 0)]
        self.assertEqual(factors.day_readings(long_sets), [])

    def test_the_check_recalculates_the_export(self):
        def day(index: int) -> dict:
            squat = [(reps, 150 * rpe.percent(reps, rating) / 100, rating)
                     for reps, rating in self.PATTERNS[index % 3]]
            pin = [(reps, 140 * rpe.percent(reps, rating) / 100, rating) for reps, rating in self.PATTERNS[0]]
            result = strength_day(f"d{index}", index * 4, squat)
            if index % 2:
                result["exercises"].append(
                    {"exerciseId": "pin", "plan": [],
                     "log": [[i, reps, kg, rating, 0, i * 180] for i, (reps, kg, rating) in enumerate(pin)]})
            return result
        export = make_export([{"id": "c0", "name": "Week 0", "days": [day(index) for index in range(20)]}])
        export.context["columns"]["exercises"] = ["id", "name", "kind", "load", "target", "baseExerciseId",
                                                  "oneRepMaxFactor"]
        export.context["exercises"] = [["squat", "Squat", "main_lift", "loaded", "reps", None, None],
                                       ["pin", "Pin Squat", "variation", "loaded", "reps", "squat", 0.80]]
        mine = factors.learned(export, {})["pin"]
        self.assertEqual(mine["days"], 10)
        self.assertEqual(mine["proposed"], 0.93)
        record = {"exerciseId": "pin", "baseExerciseId": "squat", "entered": 0.80,
                  "factor": round(mine["factor"], 3), "deviation": round(mine["deviation"], 3),
                  "measuredDays": 10, "proposed": 0.93}
        export.context["profile"] = {"learnedFactors": [record]}
        self.assertEqual(checks.check_learned_factors(export).deviations, [])
        record["factor"] = 0.80
        self.assertEqual(len(checks.check_learned_factors(export).deviations), 1)


class StrengthRules(unittest.TestCase):
    def test_weekly_row_takes_the_top_set_and_the_best_reliable_estimate(self):
        day = strength_day("d1", 0, [(5, 100, 8), (5, 110, 9), (10, 80, 9)])
        export = make_export([{"id": "c1", "name": "Week 1", "days": [day]}])
        row = strength.weekly_lift_rows(export)[("squat", "c1")]
        self.assertAlmostEqual(row["e1rmKg"], 110 / 0.837)       # 5 reps at RPE 9: 6 reps to failure
        self.assertEqual(row["hardSets"], 3)
        self.assertEqual(row["firstSetRpe"], 9)                  # first set at the top weight
        self.assertEqual(strength.tonnage(day, export), 5 * 100 + 5 * 110 + 10 * 80)

    def test_planned_top_set_goes_by_the_weight_the_app_suggests(self):
        plan = [[0, 8, 7.5, 70], [1, 8, 9, 65], [2, 8, 9, 65]]
        day = {"id": "d1", "date": stamp(0, 0), "type": "strength", "status": "planned",
               "exercises": [{"exerciseId": "squat", "plan": plan, "log": []}]}

        def planned_rpe(**block) -> float | None:
            export = make_export([], blocks=[{
                "id": "block", "name": "Block", "startDate": stamp(0, 0), "status": "closed",
                "cycles": [{"id": "c1", "name": "Week 1", "days": [day]}], **block}])
            return strength.weekly_lift_rows(export)[("squat", "c1")]["plannedRpe"]

        # With a 1RM the app suggests 76.2 kg for 8 at RPE 9 and 72.75 kg for 8 at RPE 7.5,
        # whatever weights the plan carries.
        self.assertEqual(planned_rpe(plannedOneRepMaxes={"squat": 100}), 9)
        # Without one only the written weights are left.
        self.assertEqual(planned_rpe(), 7.5)

    def test_planned_weight_and_the_one_rep_max_of_the_day(self):
        self.assertAlmostEqual(strength.planned_weight({"reps": 5, "rpe": 8, "weightKg": 60}, 100, 0.5), 81.0)
        self.assertAlmostEqual(strength.planned_weight({"reps": 5, "rpe": 8, "weightKg": 60}, 100, 2.5), 80.0)
        self.assertEqual(strength.planned_weight({"reps": 5, "rpe": 0, "weightKg": 60}, 100, 0.5), 60)
        self.assertEqual(strength.planned_weight({"reps": 5, "rpe": 8, "weightKg": None}, None, 0.5), 0)

        day = {"id": "d1", "date": stamp(10, 0)}
        history = {"columns": {"oneRepMaxValues": ["exerciseId", "kg", "source"]}, "oneRepMaxHistory": [
            {"effectiveDate": stamp(5), "values": [["squat", 150, "entered"]]},
            {"effectiveDate": stamp(10, 18), "values": [["squat", 160, "entered"]]},
            {"effectiveDate": stamp(20), "values": [["squat", 170, "entered"]]}]}
        export = Export(context=make_export([]).context, history=history)
        self.assertEqual(strength.working_one_rep_max("squat", {"status": "closed"}, day, export), 160)
        frozen = {"status": "closed", "plannedOneRepMaxes": {"squat": 140}}
        self.assertEqual(strength.working_one_rep_max("squat", frozen, day, export), 140)
        early = {"id": "d0", "date": stamp(0, 0)}
        self.assertIsNone(strength.working_one_rep_max("squat", {"status": "closed"}, early, export))
        self.assertEqual(strength.working_one_rep_max("squat", {"status": "active"}, early, export), 150)

    def _deloads(self, hard_sets: list[int], rules_version: int, flags: list | None = None) -> list[int]:
        cycles = [{"id": f"c{index}", "name": f"Week {index}",
                   "days": [strength_day(f"d{index}", index * 7, [(5, 100, 8)] * count)]}
                  for index, count in enumerate(hard_sets)]
        for cycle, flag in zip(cycles, flags or []):
            if flag is not None:
                cycle["deload"] = flag
        export = make_export(cycles, weeklySeries={"rulesVersion": rules_version})
        table = strength.weekly_lift_rows(export)
        return [table[("squat", cycle["id"])]["deload"] for cycle in cycles]

    def test_deload_against_the_median_of_the_weeks(self):
        self.assertEqual(self._deloads([8, 8, 4, 2], 3), [0, 0, 0, 1])    # median 6
        self.assertEqual(self._deloads([8, 8, 4, 2], 2), [0, 0, 1, 1])    # upper middle week: 8

    def test_a_marked_block_is_not_guessed_by_volume(self):
        # A short first week marked as none, the last as a deload: only the flags count.
        self.assertEqual(self._deloads([2, 8, 8, 2], 13, [False, False, False, True]), [0, 0, 0, 1])
        # One marked week is enough: the unmarked light week isn't guessed either.
        self.assertEqual(self._deloads([2, 8, 8, 2], 13, [None, None, None, True]), [0, 0, 0, 1])
        # Before rulesVersion 13 the unmarked light week was guessed.
        self.assertEqual(self._deloads([2, 8, 8, 2], 12, [None, None, None, True]), [1, 0, 0, 1])


class LoadRules(unittest.TestCase):
    def test_strength_session(self):
        timed = strength_day("d1", 0, [(5, 100, 8), (5, 100, 9)], durationSeconds=3600, startedAt=stamp(0, 18))
        export = make_export([{"id": "c1", "name": "Week 1", "days": [timed]}])
        session = load.strength_session(timed, export, RULES)
        self.assertAlmostEqual(session.load, 8.5 * 60 / 6)
        self.assertEqual(session.start.hour, 18)
        untimed = strength_day("d2", 1, [(5, 100, None)] * 10)
        self.assertAlmostEqual(load.strength_session(untimed, export, RULES).load, 7 * 30 / 6)
        skipped = strength_day("d3", 2, [(5, 100, 8)], status="skipped")
        self.assertIsNone(load.strength_session(skipped, export, RULES))

    def test_a_stopwatch_that_only_timed_the_typing(self):
        typed = strength_day("d1", 0, [(5, 100, 8)] * 10, durationSeconds=129)
        export = make_export([{"id": "c1", "name": "Week 1", "days": [typed]}])
        self.assertEqual(load.strength_session(typed, export, RULES).seconds, 1800)
        self.assertEqual(load.strength_session(typed, export, RULES, typed_rule=False).seconds, 129)
        brisk = strength_day("d2", 1, [(5, 100, 8)] * 10, durationSeconds=300)
        self.assertEqual(load.strength_session(brisk, export, RULES).seconds, 300)

    def test_rehab_sets_count_neither_as_sets_nor_with_their_rpe(self):
        day = strength_day("d1", 0, [(5, 100, 8)])
        day["exercises"].append({"exerciseId": "band", "log": [[0, 15, 0, 10, 0, 0], [1, 15, 0, 10, 0, 0]]})
        export = make_export([{"id": "c1", "name": "Week 1", "days": [day]}])
        session = load.strength_session(day, export, RULES)
        self.assertEqual(session.detail["performedSets"], 1)
        self.assertEqual(session.detail["meanRpe"], 8)

    def test_a_block_that_ended_early_stops_after_its_last_trained_day(self):
        early_days = [strength_day("e0", 0, [(5, 100, 8)]), strength_day("e2", 2, [(5, 100, 8)])]
        early_days += [{"id": f"o{day}", "date": stamp(day, 0), "type": "strength", "status": "planned"}
                       for day in (4, 7, 9, 11)]
        export = make_export([{"id": "c1", "name": "Week 1", "days": early_days}])
        export.context["blocks"].append({
            "id": "next", "name": "Next", "startDate": stamp(4, 0), "status": "active",
            "cycles": [{"id": "n1", "name": "Week 1",
                        "days": [strength_day(f"n{day}", day, [(5, 100, 8)]) for day in (4, 7)]}]})
        rows = [{"date": stamp(day), "kind": "strength", "load": 10, "minutes": 60} for day in (0, 2, 4, 7)]
        table = load.block_rows(export, rows, {})
        self.assertEqual(table["block"]["end"], datetime(2026, 1, 8, tzinfo=UTC))
        self.assertAlmostEqual(table["block"]["strengthLoadPerWeek"], 20)
        self.assertEqual(table["next"]["end"], datetime(2026, 1, 13, tzinfo=UTC))

    def test_ride_load_and_cap(self):
        self.assertAlmostEqual(load.intensity_load(3600, 200, 200), 100)
        self.assertAlmostEqual(load.intensity_load(3600, 400, 200), 225)

    def test_a_ride_logged_by_hand_and_imported_counts_once(self):
        def logged(day_id: str, day: int, seconds: int, **result) -> dict:
            return {"id": day_id, "date": stamp(day, 0), "type": "cycling", "status": "completed",
                    "cycling": {"result": {"source": "manual", "startedAt": stamp(day, 12),
                                           "durationSeconds": seconds, **result}}}
        days = [logged("sunday", 0, 7200), logged("monday", 1, 3600),
                logged("ridden", 2, 3600, segments=[{"index": 0, "actualSeconds": 3600}])]
        export = make_export([{"id": "c1", "name": "Week 1", "days": days}],
                             activities=[["edge", stamp(0, 7), "ride", "", 7000, 7500, 180, None, None],
                                         ["run", stamp(1, 7), "run", "", 3600, 3600, None, 140, None],
                                         ["twice", stamp(2, 7), "ride", "", 3600, 3600, 180, None, None]])
        # Sunday's log is the Edge's ride; Monday's run isn't a ride; a ride recorded live has segments.
        self.assertEqual(load.covered_logs(export), {"sunday"})
        self.assertTrue(load.similar_duration(7200, 7500))
        self.assertFalse(load.similar_duration(7200, 3600))

    def test_curves_start_with_the_mean_of_the_first_42_days(self):
        first = date(2026, 1, 5)
        daily = {first: 84.0}
        seeded = load.curves(daily, first + timedelta(days=1), RULES, seeded=True)
        self.assertAlmostEqual(seeded[first][0], 2 + (84 - 2) / 42)
        self.assertAlmostEqual(seeded[first][1], 2 + (84 - 2) / 7)
        plain = load.curves(daily, first + timedelta(days=1), RULES, seeded=False)
        self.assertAlmostEqual(plain[first][0], 2.0)
        self.assertAlmostEqual(plain[first + timedelta(days=1)][0], 2 - 2 / 42)


class ProfileOfTheDay(unittest.TestCase):
    def timeline(self, profile: dict, figures: list[dict], rules_version: int | None = None) -> Timeline:
        return Timeline(make_export([], profile=profile), figures, legacy=False, rules_version=rules_version)

    def ride(self, day: int, **figures) -> dict:
        return {"start": datetime(2026, 1, 5, 10, tzinfo=UTC) + timedelta(days=day), **figures}

    def test_known_then_estimated_then_borrowed(self):
        profile = {"createdAt": stamp(0), "power": {"thresholdWatts": 250, "testedAt": stamp(50)}}
        rides_ = [self.ride(day, best20=200 + day, best5=260, hr5s=170 + day) for day in (10, 20, 30)]
        timeline = self.timeline(profile, rides_)
        after_test = timeline.at(self.ride(55)["start"])
        self.assertEqual(after_test["thresholdWatts"], 250)
        self.assertNotIn("thresholdWatts", after_test["estimated"])
        third = timeline.at(rides_[2]["start"])                   # the ride itself counts
        self.assertEqual(third["thresholdWatts"], round(230 * 0.95 + 1e-9))
        self.assertEqual(third["mapWatts"], 260)
        self.assertEqual(third["maxHeartRate"], 200)
        self.assertIn("thresholdWatts", third["estimated"])
        second = timeline.at(rides_[1]["start"])                  # only two rides: borrowed
        self.assertEqual(second["thresholdWatts"], 250)
        self.assertIn("thresholdWatts", second["estimated"])
        self.assertNotIn("thresholdHeartRate", third)             # today's profile has no LTHR

    def test_the_estimate_holds_a_year_and_fades_and_a_started_ride_keeps_its_values(self):
        profile = {"createdAt": stamp(0), "power": {"thresholdWatts": 250, "testedAt": stamp(400)}}
        rides_ = [self.ride(day, best20=300) for day in (0, 1, 2)]
        timeline = self.timeline(profile, rides_)
        self.assertEqual(timeline.at(self.ride(89)["start"])["thresholdWatts"], 285)
        self.assertEqual(timeline.at(self.ride(91)["start"])["thresholdWatts"], 285)   # 89 days old
        # The newest ride 160 days old: 70 days past the 90, 5 % off.
        self.assertEqual(timeline.at(self.ride(162)["start"])["thresholdWatts"], round(285 * 0.95 + 1e-9))
        # Issue #758 (rulesVersion 9): not below 90 % for the year, then on until two years.
        self.assertEqual(timeline.at(self.ride(366)["start"])["thresholdWatts"], round(285 * 0.9 + 1e-9))
        untested = self.timeline({"createdAt": stamp(0), "power": {"thresholdWatts": 250, "testedAt": stamp(2000)}},
                                 rides_)
        self.assertEqual(untested.at(self.ride(729)["start"])["thresholdWatts"], 183)   # 285 × 0.641
        self.assertEqual(untested.at(self.ride(731)["start"])["thresholdWatts"], 250)   # fewer than 3 rides left
        unfloored = self.timeline(profile, rides_, rules_version=8)
        self.assertEqual(unfloored.at(self.ride(300)["start"])["thresholdWatts"], round(285 * (1 - 0.005 * 208 / 7)))
        self.assertEqual(unfloored.at(self.ride(366)["start"])["thresholdWatts"], 250)
        # Up to rulesVersion 4: 90 days, then the oldest known value.
        older = self.timeline(profile, rides_, rules_version=4)
        self.assertEqual(older.at(self.ride(91)["start"])["thresholdWatts"], 250)
        kept = timeline.at(self.ride(89)["start"], started={"thresholdWatts": 240})
        self.assertEqual(kept["thresholdWatts"], 240)
        self.assertEqual(kept["estimated"], [])

    def test_an_easy_phase_keeps_the_ftp_of_the_test(self):
        """Issue #746: two easy rides, a test at 221 W, then eight months of easy weekly rides at
        130-150 W; no FTP entered for that time."""
        profile = {"createdAt": stamp(0), "maxHeartRate": 185, "thresholdHeartRate": 170,
                   "power": {"thresholdWatts": 250, "testedAt": stamp(1000)}}
        rides_ = [self.ride(-2, best20=140), self.ride(-1, best20=140), self.ride(0, best20=221, hr20=174)]
        rides_ += [self.ride(day, best20=130 + day % 21, hr20=150) for day in range(7, 245, 7)]
        timeline = self.timeline(profile, rides_)
        test = rides_[2]
        previous = None
        for ride in rides_[2:]:
            age = (ride["start"] - test["start"]).total_seconds() / 86_400
            day = timeline.at(ride["start"])
            fade = 1 if age <= 90 else 1 - 0.005 * (age - 90) / 7
            self.assertGreaterEqual(day["thresholdWatts"], round(0.95 * 221 * fade))
            self.assertEqual(day["thresholdHeartRate"], 165)     # 95 % of the test's 174
            if previous:
                self.assertLessEqual(previous - day["thresholdWatts"], 0.01 * previous + 0.5)
            previous = day["thresholdWatts"]
        self.assertEqual(timeline.hard_heart_rates, [None, None, 174] + [None] * len(rides_[3:]))

    def test_the_max_heart_rate_reaches_two_years_back(self):
        profile = {"createdAt": stamp(0), "power": {"thresholdWatts": 250, "testedAt": stamp(2000)}}
        july = datetime(2026, 7, 10, 10, tzinfo=UTC)
        rides_ = [{"start": july, "hr5s": 185}]
        rides_ += [{"start": datetime(2027, 1, 4, 10, tzinfo=UTC) + timedelta(days=7 * week), "hr5s": 150 + week % 11}
                   for week in range(0, 120)]
        timeline = self.timeline(profile, rides_)
        self.assertEqual(timeline.at(datetime(2027, 1, 10, tzinfo=UTC))["maxHeartRate"], 185)
        self.assertEqual(timeline.at(datetime(2027, 8, 10, tzinfo=UTC))["maxHeartRate"], 185)
        # Issue #758: two years on a beat less, not the easy rides' 160; before it, 160.
        self.assertEqual(timeline.at(datetime(2028, 8, 10, tzinfo=UTC))["maxHeartRate"], 184)
        before = self.timeline(profile, rides_, rules_version=8)
        self.assertEqual(before.at(datetime(2028, 8, 10, tzinfo=UTC))["maxHeartRate"], 160)
        older = self.timeline(profile, rides_, rules_version=4)
        self.assertEqual(older.at(datetime(2027, 1, 10, tzinfo=UTC))["maxHeartRate"], 160)  # the year only

    def easy_weeks(self, hard_heart_rate: int = 174, rules_version: int | None = None) -> Timeline:
        """Issue #743: FTP 200 W, LTHR entered later; one hard ride on day 10, easy ones after it."""
        profile = {"createdAt": stamp(0), "maxHeartRate": 185, "thresholdHeartRate": 170,
                   "power": {"thresholdWatts": 200, "testedAt": stamp(1000)}}
        rides_ = [self.ride(10, best20=195, hr20=hard_heart_rate)]
        rides_ += [self.ride(day, best20=120, hr20=185 if day == 50 else 140) for day in range(20, 201, 10)]
        return self.timeline(profile, rides_, rules_version=rules_version)

    def test_the_lthr_comes_from_hard_rides_of_the_year_before(self):
        timeline = self.easy_weeks()
        day = timeline.at(self.ride(150)["start"])
        self.assertEqual(day["thresholdHeartRate"], 165)           # 95 % of 174, not the easy 185
        self.assertIn("thresholdHeartRate", day["estimated"])
        year_on = timeline.at(self.ride(380)["start"])             # a year on: still held
        self.assertEqual(year_on["thresholdHeartRate"], 165)
        faded = timeline.at(self.ride(739)["start"])               # 165.3 − 364/365
        self.assertEqual(faded["thresholdHeartRate"], 164)
        later = timeline.at(self.ride(741)["start"])               # #758: two years on, still sinking
        self.assertEqual(later["thresholdHeartRate"], 164)
        self.assertEqual(timeline.at(self.ride(999)["start"])["thresholdHeartRate"], 164)   # 165.3 − 624/365
        two_years = self.easy_weeks(rules_version=8).at(self.ride(741)["start"])
        self.assertEqual(two_years["thresholdHeartRate"], 170)     # before #758: today's value
        older = self.easy_weeks(rules_version=7).at(self.ride(380)["start"])
        self.assertEqual(older["thresholdHeartRate"], 170)         # before #756: a year only
        guarded = self.easy_weeks(hard_heart_rate=150).at(self.ride(150)["start"])
        self.assertEqual(guarded["thresholdHeartRate"], 170)       # 143 is below 85 % of 185


class FocusRules(unittest.TestCase):
    """calculation-rules.md › "Focus" (#658)."""

    @staticmethod
    def _export(rules_version: int = 3, **context) -> Export:
        # Weeks of 8, 8, 8 and 2 hard sets: the last one is a deload by volume.
        plan = [(0, 8, 100), (30, 8, 95), (35, 8, 90), (40, 2, 110)]
        cycles = [{"id": f"c{index}", "name": f"Week {index}",
                   "days": [strength_day(f"d{index}", day, [(5, kg, 8)] * count)]}
                  for index, (day, count, kg) in enumerate(plan)]
        return make_export(cycles, weeklySeries={"rulesVersion": rules_version}, **context)

    def test_now_is_the_best_of_six_weeks_and_deload_days_drop_out(self):
        export = self._export()
        samples = strength.lift_day_estimates(export, "squat", strength.weekly_lift_rows(export))
        self.assertEqual([round(value, 1) for _, value in samples], [123.3, 117.1, 111.0])
        current, recent, best = strength.focus_now_and_best(samples, export.exported_at)
        self.assertEqual((current[0].date().isoformat(), round(current[1], 1), recent), ("2026-02-04", 117.1, True))
        self.assertEqual((best[0].date().isoformat(), round(best[1], 1)), ("2026-01-05", 123.3))
        later, recent, _ = strength.focus_now_and_best(samples, export.exported_at + timedelta(days=60))
        self.assertEqual((round(later[1], 1), recent), (111.0, False))   # the newest, not recent

    def test_the_focus_section_against_the_recalculation(self):
        weeks = [{"start": (date(2026, 3, 2) - timedelta(weeks=back)).isoformat() + "T00:00:00+00:00",
                  "rideHours": 0, "rides": 0, "strengthSessions": 0} for back in range(11, -1, -1)]
        weeks[-2].update(rideHours=1.5, rides=1, strengthSessions=1)
        focus = {"standing": [{"exerciseId": "squat", "name": "Squat", "unit": "kg", "now": 117.1,
                               "nowDate": "2026-02-04T00:00:00+00:00", "nowRecent": True, "best": 123.3,
                               "bestDate": "2026-01-05T00:00:00+00:00"}],
                 "weeks": weeks}
        load = {"rules": RULES, "columns": {"weeks": ["week", "rideMinutes", "rideSessions", "strengthSessions"]},
                "weeks": [["2026-02-23T00:00:00+00:00", 90, 1, 1]]}
        export = self._export(focus=focus, trainingLoad=load)
        results = checks.check_focus(export, {}, False)
        self.assertEqual([check.deviations for check in results], [[], []])
        self.assertTrue(all(check.compared for check in results))
        focus["standing"][0]["now"] = 120.0
        focus["weeks"][-2]["rides"] = 2
        results = checks.check_focus(export, {}, False)
        self.assertEqual([len(check.deviations) for check in results], [1, 1])

    def test_equal_sets_are_one_measurement_and_only_rated_usable_sets_count(self):
        sets = [(5, 100, 8), (5, 100, 9), (3, 110, None), (3, 110, 8.5), (1, 120, 5), (14, 60, 8)]
        export = make_export([{"id": "c0", "name": "Week 0", "days": [strength_day("d0", 0, sets)]}])
        measured = strength.lift_measurements(export, "squat")
        # The second 5 x 100 belongs to the first group, the unrated triple measures nothing, the
        # single at RPE 5 and the set of 14 are outside what the table can read.
        self.assertEqual([entry[1:5] for entry in measured], [(100, 5, 8, 0), (110, 3, 8.5, 1)])
        # #1091: a group is read after the rated sets before it (the unrated triple tires nothing),
        # and the day (rated per row) teaches no fatigue.
        self.assertEqual([entry[5:] for entry in measured], [(0, False, 1), (2, False, 1)])

    def test_a_day_rated_per_set_measures_every_rated_set_after_the_sets_before(self):
        sets = [(5, 100, 8), (5, 100, 8.5), (5, 100, None), (5, 100, 9)]
        cycles = [{"id": "c0", "name": "Week 0", "days": [strength_day("d0", 0, sets, ratedPerSet=True)]}]
        measured = strength.lift_measurements(make_export(cycles), "squat")
        self.assertEqual([entry[1:] for entry in measured],
                         [(100, 5, 8, 0, 0, True, 3), (100, 5, 8.5, 1, 1, True, 3), (100, 5, 9, 2, 2, True, 3)])
        # The day together weighs about as one set: each error is widened by the square root of three.
        self.assertAlmostEqual(strength._measurement_error(5, 8, 0, 3), 0.056 * math.sqrt(3))
        # An export of older rules reads it in groups and as fresh sets, as its app computed.
        old = make_export(cycles, weeklySeries={"rulesVersion": 10})
        self.assertEqual([entry[1:] for entry in strength.lift_measurements(old, "squat")],
                         [(100, 5, 8, 0, 0, False, 1)])
        self.assertEqual(strength.general_fatigue(old), 0.0)
        self.assertEqual(strength.general_fatigue(make_export(cycles)), 0.02)

    def test_the_running_estimate_weighs_and_ages(self):
        export = self._export()
        states = strength.estimate_states(strength.lift_measurements(export, "squat"))
        self.assertEqual([state[0].isoformat() for state in states],
                         ["2026-01-05", "2026-02-04", "2026-02-09", "2026-02-14"])
        # By hand: a set of five at RPE 8 reads as kg / 0.811 with an error of 2 + 2 + 1.6 = 5.6 %.
        noise = 0.056 ** 2
        mean, variance, last = math.log(100 / 0.811), noise, 0
        for day, kg in [(30, 95), (35, 90), (40, 110)]:
            variance += (day - last) * 0.004 ** 2
            gain = variance / (variance + noise)
            mean += gain * (math.log(kg / 0.811) - mean)
            variance *= 1 - gain
            last = day
        self.assertAlmostEqual(states[-1][1], math.exp(mean), places=6)
        self.assertAlmostEqual(states[-1][2], math.sqrt(variance), places=9)
        now = strength.estimate_now(states, export.exported_at.date())
        grown = math.sqrt(variance + 20 * 0.004 ** 2)
        self.assertAlmostEqual(now["band"], math.exp(mean) * grown * 1.28, places=6)
        self.assertEqual((now["sessions"], now["day"].isoformat()), (3, "2026-02-14"))
        # Two months on nothing was measured in the window, and the spread has grown.
        later = strength.estimate_now(states, export.exported_at.date() + timedelta(days=60))
        self.assertEqual(later["sessions"], 0)
        self.assertGreater(later["band"], now["band"])

    def test_now_of_a_lift_is_the_estimate_once_the_export_carries_it(self):
        export = self._export()
        now = strength.estimate_now(strength.estimate_states(strength.lift_measurements(export, "squat")),
                                    export.exported_at.date())
        entry = {"exerciseId": "squat", "name": "Squat", "unit": "kg", "now": round(now["kg"], 1),
                 "nowBand": round(now["band"], 1), "nowSessions": 3, "nowDate": "2026-02-14T00:00:00+00:00",
                 "nowRecent": True, "recent": 117.1, "recentDate": "2026-02-04T00:00:00+00:00",
                 "best": 123.3, "bestDate": "2026-01-05T00:00:00+00:00"}
        export = self._export(focus={"standing": [entry], "weeks": []})
        standing = checks.check_focus(export, {}, False)[0]
        self.assertEqual(standing.deviations, [])
        entry["nowBand"] = round(now["band"], 1) + 1
        entry["recent"] = 111.0
        standing = checks.check_focus(export, {}, False)[0]
        self.assertEqual(sorted(deviation["what"] for deviation in standing.deviations), ["nowBand", "recent"])

    def test_best_of_a_lift_is_the_estimates_highest_state_since_rules_version_6(self):
        export = self._export()
        states = strength.estimate_states(strength.lift_measurements(export, "squat"))
        now = strength.estimate_now(states, export.exported_at.date())
        best = strength.estimate_best(states, export.exported_at.date())
        # The first day reads highest (123.3 kg) and starts the filter, so it stays the highest state.
        self.assertEqual(best[0].isoformat(), "2026-01-05")
        self.assertAlmostEqual(best[1], max(state[1] for state in states))
        # The 110 kg deload day reads 135.6 kg but moves the estimate only by its share.
        self.assertLess(states[-1][1], 135.6 - 5)
        self.assertIsNone(strength.estimate_best(states, date(2025, 12, 1)))
        entry = {"exerciseId": "squat", "name": "Squat", "unit": "kg", "now": round(now["kg"], 1),
                 "nowBand": round(now["band"], 1), "nowSessions": 3, "nowDate": "2026-02-14T00:00:00+00:00",
                 "nowRecent": True, "recent": 117.1, "recentDate": "2026-02-04T00:00:00+00:00",
                 "best": round(best[1], 1), "bestDate": "2026-01-05T00:00:00+00:00"}
        standing = checks.check_focus(self._export(5, focus={"standing": [entry], "weeks": []}), {}, False)[0]
        self.assertEqual(standing.deviations, [])
        # An older export keeps the highest day value, and says so.
        standing = checks.check_focus(self._export(4, focus={"standing": [entry], "weeks": []}), {}, False)[0]
        self.assertTrue(any("rulesVersion 6" in note for note in standing.notes))

    def test_the_best_state_beats_a_single_strong_day(self):
        # Four days at 100 x 5 @ 8, then one at 108: the estimate's best moves only by the gain.
        days = [strength_day(f"d{index}", index * 7, [(5, kg, 8)])
                for index, kg in enumerate([100, 100, 100, 100, 108])]
        export = make_export([{"id": "c0", "name": "Week 0", "days": days}], weeklySeries={"rulesVersion": 6})
        states = strength.estimate_states(strength.lift_measurements(export, "squat"))
        best = strength.estimate_best(states, export.exported_at.date())
        self.assertEqual(best[0], states[-1][0])
        self.assertLess(best[1], 108 / 0.811 * 0.97)
        self.assertGreater(best[1], 100 / 0.811)
        # In the focus section: from rulesVersion 6 on the best state, before it the strong day.
        day_best = round(108 / 0.811, 1)
        for version, stated, wrong in [(6, round(best[1], 1), day_best), (5, day_best, round(best[1], 1))]:
            entry = {"exerciseId": "squat", "name": "Squat", "unit": "kg", "nowBand": 1.0, "recent": day_best,
                     "best": stated, "bestDate": f"{best[0].isoformat()}T00:00:00+00:00"}
            context = {"focus": {"standing": [entry], "weeks": []}, "weeklySeries": {"rulesVersion": version}}
            export = make_export([{"id": "c0", "name": "Week 0", "days": days}], **context)
            standing = checks.check_focus(export, {}, False)[0]
            self.assertEqual([d["what"] for d in standing.deviations if d["what"].startswith("best")], [], version)
            entry["best"] = wrong
            standing = checks.check_focus(export, {}, False)[0]
            self.assertEqual([d["what"] for d in standing.deviations if d["what"].startswith("best")], ["best"],
                             version)

    def test_skipped_without_a_focus_section(self):
        results = checks.check_focus(self._export(), {}, False)
        self.assertTrue(all(check.skipped for check in results))


class ThresholdEstimate(unittest.TestCase):
    NOW = datetime(2026, 1, 5, 10, tzinfo=UTC) + timedelta(days=60)

    @staticmethod
    def segments(noise: float = 0.0) -> list[dict]:
        """Six rides on the line 62 + 0.5 x W, every second one `noise` beats above it."""
        found = []
        for index in range(6):
            offset = noise if index % 2 == 0 else -noise
            start = datetime(2026, 1, 5, 10, tzinfo=UTC) + timedelta(days=10 + index * 7)
            for watts in (120.0, 190.0):
                found.append({"date": start, "seconds": 600, "watts": watts, "heartRate": 62 + 0.5 * watts + offset})
        return found

    def test_a_step_in_power_splits_the_ride_into_two_segments(self):
        found = threshold.steady_segments([120] * 600 + [190] * 600, [120] * 600 + [150] * 600)
        self.assertEqual([(s["start"], s["seconds"], s["watts"], s["heartRate"], s["wattsBefore"]) for s in found],
                         [(0, 588, 120.0, 120.0, 0.0), (618, 582, 190.0, 150.0, 122.0)])
        self.assertEqual(threshold.steady_segments([150] * 600, [130] * 300 + [None] * 300), [])
        self.assertEqual(threshold.steady_segments([60] * 600, [100] * 600), [])
        drifting = threshold.steady_segments([150] * 3000, [130] * 1200 + [140] * 1800)
        self.assertEqual(drifting[0]["heartRate"], 130.0)

    def test_recoveries_and_late_segments_do_not_count(self):
        def segment(start, watts, before=0.0):
            return {"start": start, "seconds": 600, "watts": watts, "heartRate": 130.0, "wattsBefore": before}
        light, hard = segment(0, 120.0), segment(700, 190.0, 125.0)
        recovery, late = segment(1400, 120.0, 155.0), segment(3700, 190.0, 150.0)
        self.assertEqual(threshold.counted([light, hard, recovery, late]), [light, hard])
        self.assertEqual(threshold.counted([segment(600, 100.0, 150.0)]), [])

    def test_the_estimate_and_its_band(self):
        exact = threshold.estimate(self.segments(), 193, 165, self.NOW)
        self.assertEqual((exact["watts"], exact["low"], exact["high"]), (206, 206, 206))
        self.assertEqual((exact["aerobicHeartRate"], exact["aerobicWatts"]), (132, 140))
        noisy = threshold.estimate(self.segments(4), 193, 165, self.NOW)
        self.assertEqual((noisy["watts"], noisy["low"], noisy["high"]), (206, 197, 215))
        self.assertEqual((noisy["heartRateWatts"], noisy["heartRateBand"], noisy["rides"]), (206.0, 9.0, 6))
        wide = threshold.estimate(self.segments(20), 193, 165, self.NOW)
        self.assertEqual((wide["watts"], wide["low"], wide["high"]), (193, 193, 193))
        self.assertNotIn("heartRateWatts", wide)
        self.assertEqual(wide["aerobicWatts"], 140)
        self.assertIsNone(threshold.estimate(self.segments()[:8], None, 165, self.NOW))
        self.assertEqual(threshold.threshold_heart_rate({"maxHeartRate": 185}), 165)
        self.assertEqual(threshold.threshold_heart_rate({"maxHeartRate": 185, "thresholdHeartRate": 168}), 168)

    def test_a_gap_carries_the_last_estimate_with_a_widening_band(self):
        later = self.NOW + timedelta(days=55)                      # ten weeks after the last ride
        carried = threshold.estimate(self.segments(4), 180, 165, later)
        last = datetime(2026, 1, 5, 10, tzinfo=UTC) + timedelta(days=45)
        self.assertEqual(carried["carriedFrom"], last)
        self.assertEqual(carried["watts"], 206)
        self.assertAlmostEqual(carried["heartRateBand"], 9.0 + 0.01 * 206 * 10, delta=0.1)
        self.assertEqual(carried["low"], 180)
        above = threshold.estimate(self.segments(4), 240, 165, later)
        self.assertEqual((above["watts"], above["low"]), (240, 240))
        # Issue #758 (rulesVersion 9): 181 days on still carried, faded by 6.5 %; two years on, the floor.
        faded = threshold.estimate(self.segments(4), 180, 165, last + timedelta(days=181))
        self.assertEqual(faded["carriedFrom"], last)
        self.assertEqual((faded["watts"], faded["low"], faded["high"]), (193, 180, 250))
        late = threshold.estimate(self.segments(4), 180, 165, last + timedelta(days=731))
        self.assertEqual((late["watts"], late["low"], late["high"]), (180, 180, 180))
        self.assertNotIn("carriedFrom", late)
        before = threshold.estimate(self.segments(4), 180, 165, last + timedelta(days=181), rules_version=8)
        self.assertEqual((before["watts"], before["low"], before["high"]), (180, 180, 180))

    def test_the_profile_section_against_the_recalculation(self):
        stated = {"watts": 206, "low": 197, "high": 215, "floorWatts": 193, "heartRateWatts": 206.0,
                  "heartRateBand": 9.0, "rides": 6, "thresholdHeartRate": 165, "thresholdHeartRateAssumed": True,
                  "aerobicHeartRate": 132, "aerobicWatts": 140,
                  "segments": [{**segment, "date": segment["date"].isoformat()} for segment in self.segments(4)]}
        export = make_export([], profile={"maxHeartRate": 185, "thresholdEstimate": stated})
        estimate_check, segments_check = checks.check_threshold_estimate(export, {})
        self.assertEqual(estimate_check.deviations, [])
        self.assertGreater(estimate_check.compared, 5)
        self.assertIsNotNone(segments_check.skipped)
        stated["high"] = 220                                      # a whole watt off is rounding, five are not
        self.assertEqual(len(checks.check_threshold_estimate(export, {})[0].deviations), 1)
        self.assertIsNotNone(checks.check_threshold_estimate(make_export([]), {})[0].skipped)


class BikeStanding(unittest.TestCase):
    """calculation-rules.md › "Focus" (#748): the bike's "now" is the running FTP estimate's 20 minutes."""

    LAST_RIDE = datetime(2026, 1, 5, 10, tzinfo=UTC) + timedelta(days=45)

    def _export(self, noise: float, floor: int, day: int = 60, rules_version: int = 7, **entry) -> Export:
        segments = ThresholdEstimate.segments(noise)
        stated = {"floorWatts": floor, "segments": [{**segment, "date": segment["date"].isoformat()}
                                                    for segment in segments]}
        focus = {"standing": [{"name": "Bike", "unit": "W", **entry}], "weeks": []}
        return make_export([], exportedAt=stamp(day), profile={"maxHeartRate": 185, "thresholdEstimate": stated},
                           focus=focus, weeklySeries={"rulesVersion": rules_version})

    @staticmethod
    def _deviations(export: Export) -> list[str]:
        return sorted(deviation["what"] for deviation in checks.check_focus(export, {}, False)[0].deviations)

    def test_now_is_the_estimate_as_twenty_minutes(self):
        segments = ThresholdEstimate.segments(4)
        found = threshold.estimate(segments, 193, 165, ThresholdEstimate.NOW)
        ride_now = threshold.focus_now(found, segments, ThresholdEstimate.NOW)
        # 206 W with 197-215 W: 216.8 W for 20 minutes, +-9.5 W, from the six rides, dated to the last.
        self.assertAlmostEqual(ride_now["watts"], 206 / 0.95)
        self.assertAlmostEqual(ride_now["band"], 9 / 0.95)
        self.assertEqual((ride_now["sessions"], ride_now["day"], ride_now["recent"]), (6, self.LAST_RIDE, True))
        entry = {"now": 216.8, "nowBand": 9.5, "nowSessions": 6, "nowDate": self.LAST_RIDE.isoformat(),
                 "nowRecent": True, "recent": None}
        self.assertEqual(self._deviations(self._export(4, 193, **entry)), [])
        # The best 20 minutes of six weeks (here none) are no longer "now".
        self.assertEqual(self._deviations(self._export(4, 193, **{**entry, "now": 180.0})), ["now"])

    def test_a_carried_estimate_is_dated_to_its_day_and_not_recent(self):
        later = ThresholdEstimate.NOW + timedelta(days=55)
        segments = ThresholdEstimate.segments(4)
        ride_now = threshold.focus_now(threshold.estimate(segments, 180, 165, later), segments, later)
        self.assertEqual((ride_now["day"], ride_now["recent"], ride_now["sessions"]), (self.LAST_RIDE, False, 6))
        entry = {"now": round(ride_now["watts"], 1), "nowBand": round(ride_now["band"], 1), "nowSessions": 6,
                 "nowDate": self.LAST_RIDE.isoformat(), "nowRecent": False, "recent": None}
        self.assertEqual(self._deviations(self._export(4, 180, day=115, **entry)), [])
        self.assertEqual(self._deviations(self._export(4, 180, day=115, **{**entry, "nowRecent": True})),
                         ["nowRecent"])

    def test_without_the_heart_rate_now_keeps_the_old_rule(self):
        # Too wide a band: only the floor, which is no estimate of the form.
        segments = ThresholdEstimate.segments(20)
        self.assertIsNone(threshold.focus_now(threshold.estimate(segments, 193, 165, ThresholdEstimate.NOW),
                                              segments, ThresholdEstimate.NOW))
        self.assertEqual(self._deviations(self._export(20, 193, recent=None)), [])
        self.assertEqual(self._deviations(self._export(20, 193, recent=None, now=203.2, nowBand=1.0)),
                         ["now", "nowBand"])

    def test_an_export_before_rules_version_7_keeps_the_old_rule(self):
        export = self._export(4, 193, rules_version=6, recent=None)
        standing = checks.check_focus(export, {}, False)[0]
        self.assertEqual(standing.deviations, [])
        self.assertTrue(any("rulesVersion 7" in note for note in standing.notes))
        self.assertEqual(self._deviations(self._export(4, 193, rules_version=6, recent=None, now=216.8)), ["now"])


class WholeRun(unittest.TestCase):
    def test_a_consistent_export_has_no_deviation_and_a_wrong_value_shows(self):
        day = strength_day("d1", 0, [(5, 100, 8), (5, 110, 9)], durationSeconds=3000, tonnageKg=1050)
        export = make_export(
            [{"id": "c1", "name": "Week 1", "days": [day]}],
            weeklySeries={"rulesVersion": 3,
                          "columns": {"lifts": ["weekStart", "blockId", "cycleId", "deload", "e1rmKg", "hardSets",
                                                "plannedHardSets", "firstSetRpe", "plannedRpe"]},
                          "lifts": {"squat": [[stamp(0, 0), "block", "c1", 0, 110 / 0.837, 2, 2, 9, 9]]}},
            trainingLoad={"rules": RULES, "columns": {"sessions": ["date", "id", "kind", "imported", "minutes",
                                                                    "load", "method", "strain"]},
                          "sessions": [[stamp(0, 0), "d1", "strength", 0, 50, 8.5 * 50 / 6, "sessionRPE", 1]]})
        results, _ = checks.run(export, [])
        self.assertEqual([check.deviations for check in results if check.deviations], [])
        export.context["trainingLoad"]["sessions"][0][5] = 99.0
        results, _ = checks.run(export, [])
        self.assertEqual(sum(len(check.deviations) for check in results), 1)


if __name__ == "__main__":
    unittest.main()
