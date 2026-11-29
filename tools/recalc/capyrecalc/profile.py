"""FTP, max heart rate and LTHR of a given day
(docs/interchange/export-v2.md › "Power profile history")."""

from __future__ import annotations

from datetime import datetime, timedelta

from .export import Export, days_of, parse_date

ESTIMATE_DAYS = 90
ESTIMATE_MIN_RIDES = 3
FTP_SHARE_OF_20_MIN = 0.95
LTHR_SHARE_OF_20_MIN = 0.95
# Issue #743: the LTHR of a day from the hard rides of the year before (as #736).
HARD_RIDE_DAYS = 365
HARD_RIDE_SHARE_OF_FTP = 0.95
LTHR_MIN_SHARE_OF_MAX_HEART_RATE = 0.85
MIN_MAX_HEART_RATE = 150
# Issue #746 (rulesVersion 5): FTP and MAP hold the rides of the year before, each fading by 0.5 %
# per week once older than ESTIMATE_DAYS; the maximum heart rate reads two years back.
HELD_ESTIMATE_RULES_VERSION = 5
ESTIMATE_HOLD_DAYS = 365
ESTIMATE_FADE_PER_WEEK = 0.005
MAX_HEART_RATE_LOOKBACK_DAYS = 730
# Issue #756 (rulesVersion 8): a hard ride's LTHR holds for a year, then fades by a beat a year
# until two years after it.
HELD_LTHR_RULES_VERSION = 8
HARD_RIDE_HOLD_DAYS = 365
HELD_HARD_RIDE_DAYS = 730
LTHR_FADE_PER_YEAR = 1.0
# Issue #758 (rulesVersion 9): FTP and MAP keep 90 % of a ride's figure until it is a year old, then
# fade on until two years; the LTHR and the maximum heart rate hold the rides of five years, each
# fading by a beat a year after the first.
PHYSIOLOGY_RULES_VERSION = 9
ESTIMATE_FLOOR_SHARE = 0.9
ESTIMATE_PLATEAU_DAYS = 365
ESTIMATE_LOOKBACK_DAYS = 730
HELD_LOOKBACK_DAYS = 1826
KEYS = ("sprintWatts", "anaerobicWatts", "mapWatts", "thresholdWatts", "maxHeartRate",
        "thresholdHeartRate")


def started_with(result: dict) -> dict:
    """The profile values a ride trained in Capybara started with (`result.scaling`)."""
    scaling = result.get("scaling") or {}
    values = {key: value for key, value in (scaling.get("profile") or {}).items()
              if key in KEYS and value is not None}
    if scaling.get("maxHeartRate"):
        values["maxHeartRate"] = scaling["maxHeartRate"]
    return values


def _whole(value: float) -> int:
    """Rounds like the app: halves away from zero."""
    return int(value + 0.5)


def _lthr_fade(age_days: float) -> float:
    """The beats a hard ride's LTHR has lost at `age_days` (rulesVersion 8)."""
    if age_days <= HARD_RIDE_HOLD_DAYS:
        return 0.0
    return LTHR_FADE_PER_YEAR * (age_days - HARD_RIDE_HOLD_DAYS) / 365


def fade(age_days: float, floored: bool = True) -> float:
    """The share of a ride's figure a held estimate keeps at `age_days`: rulesVersion 5 without a
    floor; rulesVersion 9 (`floored`) not below 90 % until a year, then on from there."""
    if age_days <= ESTIMATE_DAYS:
        return 1.0
    if not floored:
        return 1 - ESTIMATE_FADE_PER_WEEK * (age_days - ESTIMATE_DAYS) / 7
    if age_days <= ESTIMATE_PLATEAU_DAYS:
        return max(ESTIMATE_FLOOR_SHARE, 1 - ESTIMATE_FADE_PER_WEEK * (age_days - ESTIMATE_DAYS) / 7)
    return ESTIMATE_FLOOR_SHARE - ESTIMATE_FADE_PER_WEEK * (age_days - ESTIMATE_PLATEAU_DAYS) / 7


class Timeline:
    """`ride_figures`: per ride its start and what it shows (`best5`, `best20` in W, `hr20` and
    `hr5s` in bpm), from the recordings and the rides trained in Capybara; needed for the
    estimates."""

    def __init__(self, export: Export, ride_figures: list[dict] | None = None, legacy: bool | None = None,
                 rules_version: int | None = None):
        profile = export.profile
        if rules_version is None:
            rules_version = export.weekly_series.get("rulesVersion", PHYSIOLOGY_RULES_VERSION)
        # Exports before rulesVersion 5 estimate FTP and MAP from 90 days, the maximum from the year.
        self.held_estimates = rules_version >= HELD_ESTIMATE_RULES_VERSION
        # Exports before rulesVersion 8 learn the LTHR from the hard rides of 365 days, unfaded.
        self.held_lthr = rules_version >= HELD_LTHR_RULES_VERSION
        # Exports before rulesVersion 9 let FTP and MAP fade without a floor over one year, and read
        # the LTHR and the maximum heart rate two years back, the maximum unfaded.
        self.physiology_limits = rules_version >= PHYSIOLOGY_RULES_VERSION
        # Exports written before #631 carry no per-ride profile values.
        self.legacy = ("ftpThen" not in export.columns("activities")) if legacy is None else legacy
        # The app keeps a ride's bests as whole watts and beats.
        self.ride_figures = sorted(
            ({**ride, **{key: _whole(ride[key]) for key in ("best5", "best20", "hr20", "hr5s") if ride.get(key)}}
             for ride in ride_figures or []),
            key=lambda ride: ride["start"])
        # Known points: (moment, values, is a history entry).
        self.points: list[tuple[datetime, dict, bool]] = []
        for entry in profile.get("powerHistory", []):
            values = {key: entry[key] for key in KEYS if entry.get(key) is not None}
            self.points.append((parse_date(entry["validFrom"]), values, True))
        for block in export.blocks:
            for _, day in days_of(block):
                if day.get("type") != "cycling" or day.get("status") != "completed":
                    continue
                result = (day.get("cycling") or {}).get("result") or {}
                values = started_with(result)
                if values and result.get("startedAt"):
                    self.points.append((parse_date(result["startedAt"]), values, False))
        self.points.sort(key=lambda point: point[0])
        self.current: dict = {key: value for key, value in (profile.get("power") or {}).items()
                              if key in KEYS and value is not None}
        for key in ("maxHeartRate", "thresholdHeartRate"):
            if profile.get(key):
                self.current[key] = profile[key]
        # Today's profile is known from its test day, else from the day the athlete was created.
        tested = (profile.get("power") or {}).get("testedAt")
        self.current_since: datetime | None = None
        if profile.get("power"):
            if tested:
                self.current_since = parse_date(tested).replace(hour=0, minute=0, second=0, microsecond=0)
            elif profile.get("createdAt"):
                self.current_since = parse_date(profile["createdAt"])
        self.uses_threshold_heart_rate = "thresholdHeartRate" in self.current
        # Per ride its 20-minute heart rate when its best 20 minutes reach 95 % of the FTP of its day.
        self.hard_heart_rates: list[int | None] = [self._hard_heart_rate(ride) for ride in self.ride_figures]

    def _hard_heart_rate(self, ride: dict) -> int | None:
        heart_rate, power = ride.get("hr20") or 0, ride.get("best20") or 0
        if heart_rate <= 0 or power <= 0:
            return None
        ftp, _ = self._value("thresholdWatts", ride["start"])
        if not ftp or power < HARD_RIDE_SHARE_OF_FTP * ftp:
            return None
        return heart_rate

    def at(self, moment: datetime, started: dict | None = None) -> dict:
        """Values at `moment` (a ride's start); `estimated` names the ones that are not known
        for that time. `started`: the values a ride trained in Capybara started with; they win."""
        if self.legacy:
            return self._legacy(moment)
        values: dict = {}
        estimated: list[str] = []
        for key in KEYS:
            if key == "thresholdHeartRate" and not self.uses_threshold_heart_rate:
                continue
            if started and started.get(key) is not None:
                values[key] = started[key]
                continue
            amount, known = self._value(key, moment)
            if amount is None:
                continue
            values[key] = amount
            if not known:
                estimated.append(key)
        values["estimated"] = estimated
        return values

    def _value(self, key: str, moment: datetime) -> tuple[float | None, bool]:
        holding = [point for point in self.points if key in point[1]]
        # The newest point at or before the moment; on a tie an entry wins over a ride's start.
        before = [point for point in holding if point[0] <= moment]
        known = max(before, key=lambda point: (point[0], point[2])) if before else None
        since = self.current_since
        if since is not None and since <= moment and (known is None or known[0] <= since):
            if key in self.current:
                return self.current[key], True
            if known is not None:
                return None, True       # cleared in today's profile: gone from its test day on
        elif known is not None:
            return known[1][key], True
        estimate = self._estimate(key, moment)
        if estimate is not None:
            return estimate, False
        if holding:
            return min(holding, key=lambda point: point[0])[1][key], False
        return self.current.get(key), False

    def _estimate(self, key: str, moment: datetime) -> int | None:
        window = self._held_estimate if self.held_estimates else self._window_estimate
        if key == "thresholdWatts":
            return window(moment, "best20", FTP_SHARE_OF_20_MIN)
        if key == "mapWatts":
            return window(moment, "best5", 1.0)
        if key == "thresholdHeartRate":
            return self._hard_ride_estimate(moment)
        if key == "maxHeartRate":
            if self.held_estimates:
                year_start = moment.replace(month=1, day=1, hour=0, minute=0, second=0, microsecond=0)
                year_end = year_start.replace(year=year_start.year + 1)
                days = HELD_LOOKBACK_DAYS if self.physiology_limits else MAX_HEART_RATE_LOOKBACK_DAYS
                first = min(year_start, moment - timedelta(days=days))
                found = [ride["hr5s"] - (_lthr_fade(max(0.0, (moment - ride["start"]).total_seconds() / 86_400))
                                         if self.physiology_limits else 0)
                         for ride in self.ride_figures
                         if ride.get("hr5s") and first <= ride["start"] < year_end]
            else:
                found = [ride["hr5s"] for ride in self.ride_figures
                         if ride.get("hr5s") and ride["start"].astimezone(moment.tzinfo).year == moment.year]
            highest = _whole(max(found, default=0))
            return highest if highest >= MIN_MAX_HEART_RATE else None
        return None                     # sprint and anaerobic capacity are never estimated

    def _window_estimate(self, moment: datetime, figure: str, share: float) -> int | None:
        """`share` of the best `figure` of the 90 days up to and including the ride itself."""
        first = moment - timedelta(days=ESTIMATE_DAYS)
        found = [ride[figure] for ride in self.ride_figures
                 if first < ride["start"] <= moment and (ride.get(figure) or 0) > 0]
        if len(found) < ESTIMATE_MIN_RIDES:
            return None
        return _whole(max(found) * share)

    def _held_estimate(self, moment: datetime, figure: str, share: float) -> int | None:
        """rulesVersion 5: the highest `share` × `figure` × fade of the rides of the 365 days up to and
        including the moment, from at least 3 rides with the figure; the fade is 1 up to 90 days of
        age, then 0.5 % less per week. rulesVersion 9: of the 730 days, the fade floored (`fade`)."""
        floored = self.physiology_limits
        first = moment - timedelta(days=ESTIMATE_LOOKBACK_DAYS if floored else ESTIMATE_HOLD_DAYS)
        held = [share * ride[figure] * fade((moment - ride["start"]).total_seconds() / 86_400, floored)
                for ride in self.ride_figures
                if first < ride["start"] <= moment and (ride.get(figure) or 0) > 0]
        if len(held) < ESTIMATE_MIN_RIDES:
            return None
        return _whole(max(held))

    def _hard_ride_estimate(self, moment: datetime) -> int | None:
        """The highest 95 % of the 20-minute heart rate of the hard rides of the 730 days up to and
        including the moment, less a beat a year beyond the first (rulesVersion 8; before: of the
        365 days, unfaded; since 9: of the 1826 days), unless below 85 % of the day's maximum heart
        rate."""
        days = (HELD_LOOKBACK_DAYS if self.physiology_limits
                else HELD_HARD_RIDE_DAYS if self.held_lthr else HARD_RIDE_DAYS)
        first = moment - timedelta(days=days)
        found = [heart_rate * LTHR_SHARE_OF_20_MIN
                 - (_lthr_fade((moment - ride["start"]).total_seconds() / 86_400) if self.held_lthr else 0)
                 for ride, heart_rate in zip(self.ride_figures, self.hard_heart_rates)
                 if heart_rate and first < ride["start"] <= moment]
        if not found:
            return None
        learned = _whole(max(found))
        maximum, _ = self._value("maxHeartRate", moment)
        if maximum and learned < LTHR_MIN_SHARE_OF_MAX_HEART_RATE * maximum:
            return None
        return learned

    def _legacy(self, moment: datetime) -> dict:
        """Before #631: the last value a ride was started with, else today's profile."""
        values = dict(self.current)
        for start, entry, _ in self.points:
            if start <= moment and "thresholdWatts" in entry:
                values["thresholdWatts"] = entry["thresholdWatts"]
        if "maxHeartRate" not in values:
            highest = max((ride.get("maxHr") or 0 for ride in self.ride_figures), default=0)
            if highest >= MIN_MAX_HEART_RATE:
                values["maxHeartRate"] = highest
        values["estimated"] = []
        return values

    def threshold_heart_rate(self, moment: datetime, rules: dict, started: dict | None = None) -> float | None:
        values = self.at(moment, started)
        if values.get("thresholdHeartRate"):
            return values["thresholdHeartRate"]
        if values.get("maxHeartRate"):
            return rules["thresholdHeartRateShare"] * values["maxHeartRate"]
        return None
