"""Steady segments and the running FTP estimate
(docs/interchange/calculation-rules.md › "Steady segments" and "Running FTP estimate")."""

from __future__ import annotations

import math
from datetime import datetime, timedelta

from .profile import PHYSIOLOGY_RULES_VERSION, fade

SMOOTHING_HALF = 15
MIN_WATTS = 80.0
TOLERANCE_WATTS = 6.0
TOLERANCE_SHARE = 0.04
MIN_SECONDS = 360
SEARCH_STRIDE = 30
SETTLING_SECONDS = 180
HEART_RATE_COVERAGE = 0.9
LOWEST_HEART_RATE = 40
HEART_RATE_SECONDS = 60
SETTLED_SECONDS = 1200

LATEST_START = 3600
RECOVERY_SHARE = 0.9
WARM_UP_SECONDS = 300
HARDER_BEFORE_SHARE = 1.1

WINDOW_DAYS = 84
LOOKBACK_DAYS = 14
MIN_RIDES = 5
MIN_SPAN_WATTS = 40.0
SLOPE_RANGE = (0.25, 1.0)
BAND_FACTOR = 1.28
MAX_BAND = 30.0
THRESHOLD_SHARE_OF_MAX_HEART_RATE = 0.89
AEROBIC_SHARE = 0.8
MAXIMUM_CARRY_DAYS = 180
# Since rulesVersion 9 (#758) the carried estimate lasts two years, fading like a past day's FTP
# estimate, and also stands in for a line whose band is too wide.
HELD_MAXIMUM_CARRY_DAYS = 730
CARRIED_GROWTH_PER_WEEK = 0.01
THRESHOLD_SHARE_OF_TWENTY_MINUTES = 0.95
# Since rulesVersion 7 (#748) the bike's "now" in focus.standing is the estimate's 20 minutes.
FOCUS_NOW_RULES_VERSION = 7


def _tenth(value: float) -> float:
    """To one decimal, halves away from zero (the values are never negative)."""
    return math.floor(value * 10 + 0.5) / 10


def _whole(value: float) -> int:
    return math.floor(value + 0.5)


def steady_segments(power: list, heart_rate: list) -> list[dict]:
    """The steady segments of a per-second series, in order."""
    count = min(len(power), len(heart_rate))
    if count < MIN_SECONDS:
        return []
    sums = [0.0]
    for watts in power[:count]:
        sums.append(sums[-1] + (watts or 0))

    def smoothed(second: int) -> float:
        lower, upper = max(0, second - SMOOTHING_HALF), min(count, second + SMOOTHING_HALF)
        return (sums[upper] - sums[lower]) / (upper - lower)

    def beats(first: int, end: int) -> list:
        return [value for value in heart_rate[first:end] if value is not None and value > LOWEST_HEART_RATE]

    segments = []
    start = 0
    while start < count:
        first = smoothed(start)
        if first < MIN_WATTS:
            start += 1
            continue
        total, end = first, start + 1
        while end < count:
            mean = total / (end - start)
            value = smoothed(end)
            if abs(value - mean) > max(TOLERANCE_WATTS, TOLERANCE_SHARE * mean):
                break
            total += value
            end += 1
        if end - start < MIN_SECONDS:
            start += SEARCH_STRIDE
            continue
        settled = end - start - SETTLING_SECONDS
        if len(beats(start + SETTLING_SECONDS, end)) > HEART_RATE_COVERAGE * settled:
            read_at = start + min(end - start, SETTLED_SECONDS)
            last = beats(read_at - HEART_RATE_SECONDS, read_at)
            if last:
                segments.append({
                    "start": start, "seconds": end - start,
                    "watts": _tenth((sums[end] - sums[start]) / (end - start)),
                    "heartRate": _tenth(sum(last) / len(last)),
                    "wattsBefore": _tenth(sums[start] / start) if start else 0.0,
                })
        start = end
    return segments


def counted(segments: list[dict]) -> list[dict]:
    """The segments of one ride the estimate reads."""
    highest = 0.0
    result = []
    for segment in sorted(segments, key=lambda item: item["start"]):
        recovery = segment["watts"] < RECOVERY_SHARE * highest
        harder_before = (segment["start"] > WARM_UP_SECONDS
                         and segment["wattsBefore"] > HARDER_BEFORE_SHARE * segment["watts"])
        highest = max(highest, segment["watts"])
        if segment["start"] < LATEST_START and not recovery and not harder_before:
            result.append(segment)
    return result


def line(segments: list[dict], now: datetime) -> dict | None:
    """Heart rate against power through the segments (`date`, `seconds`, `watts`, `heartRate`) of
    the rides in the window up to `now`; None when it doesn't stand."""
    first = now - timedelta(days=WINDOW_DAYS)
    window = [segment for segment in segments if first < segment["date"] <= now]
    rides = len({segment["date"] for segment in window})
    if rides < MIN_RIDES:
        return None
    watts = [segment["watts"] for segment in window]
    if max(watts) - min(watts) < MIN_SPAN_WATTS:
        return None
    weight = sum(segment["seconds"] for segment in window)
    mean_watts = sum(segment["seconds"] * segment["watts"] for segment in window) / weight
    mean_heart = sum(segment["seconds"] * segment["heartRate"] for segment in window) / weight
    variance = sum(segment["seconds"] * (segment["watts"] - mean_watts) ** 2 for segment in window) / weight
    covariance = sum(segment["seconds"] * (segment["watts"] - mean_watts) * (segment["heartRate"] - mean_heart)
                     for segment in window) / weight
    slope = covariance / variance
    if not SLOPE_RANGE[0] <= slope <= SLOPE_RANGE[1]:
        return None
    intercept = mean_heart - slope * mean_watts
    residual = sum(segment["seconds"] * (segment["heartRate"] - intercept - slope * segment["watts"]) ** 2
                   for segment in window) / weight * rides / (rides - 2)
    return {"slope": slope, "intercept": intercept, "rides": rides, "meanWatts": mean_watts,
            "variance": variance, "residual": residual}


def watts_at(fitted: dict, heart_rate: float) -> float:
    return (heart_rate - fitted["intercept"]) / fitted["slope"]


def band_at(fitted: dict, heart_rate: float) -> float:
    distance = watts_at(fitted, heart_rate) - fitted["meanWatts"]
    rides = fitted["rides"]
    variance = fitted["residual"] / fitted["slope"] ** 2 * (1 / rides + distance ** 2 / (fitted["variance"] * rides))
    return BAND_FACTOR * math.sqrt(variance)


def threshold_heart_rate(profile: dict) -> int | None:
    if profile.get("thresholdHeartRate"):
        return profile["thresholdHeartRate"]
    if profile.get("maxHeartRate"):
        return _whole(profile["maxHeartRate"] * THRESHOLD_SHARE_OF_MAX_HEART_RATE)
    return None


def from_heart_rate(segments: list[dict], heart_rate: int, now: datetime) -> dict | None:
    """The estimate from the heart rate on `now`: {"watts", "band", "rides"} while its band counts."""
    fitted = line(segments, now)
    if not fitted:
        return None
    band = band_at(fitted, heart_rate)
    if band > MAX_BAND:
        return None
    return {"watts": watts_at(fitted, heart_rate), "band": band, "rides": fitted["rides"]}


def carried(segments: list[dict], heart_rate: int, now: datetime,
            rules_version: int = PHYSIOLOGY_RULES_VERSION) -> dict | None:
    """#736: for a day without a counted estimate, the newest estimate from the heart rate on a ride
    day of the 180 days before `now` (rulesVersion 9: 730 days, its watts faded by its age), its band
    widened by 1 % of them per full week since, with "carriedFrom"."""
    held = rules_version >= PHYSIOLOGY_RULES_VERSION
    first = now - timedelta(days=HELD_MAXIMUM_CARRY_DAYS if held else MAXIMUM_CARRY_DAYS)
    for day in sorted({segment["date"] for segment in segments if first <= segment["date"] < now}, reverse=True):
        found = from_heart_rate(segments, heart_rate, day)
        if found:
            age = (now - day).total_seconds()
            watts = found["watts"] * (fade(age / 86_400) if held else 1)
            weeks = math.floor(age / (7 * 86_400))
            return {**found, "watts": watts, "band": found["band"] + CARRIED_GROWTH_PER_WEEK * watts * weeks,
                    "carriedFrom": day}
    return None


def estimate(segments: list[dict], floor: int | None, heart_rate: int | None, now: datetime,
             rules_version: int = PHYSIOLOGY_RULES_VERSION) -> dict | None:
    """What `profile.thresholdEstimate` states, without the proposal."""
    fitted = line(segments, now) if heart_rate else None
    result: dict = {"floorWatts": floor}
    if fitted and heart_rate:
        aerobic = _whole(heart_rate * AEROBIC_SHARE)
        result.update({"aerobicHeartRate": aerobic, "aerobicWatts": _whole(watts_at(fitted, aerobic))})
    found = None
    if heart_rate:
        # Carried over a gap without a counted estimate; before rulesVersion 9 only without a line,
        # a line with too wide a band leaving the floor.
        found = from_heart_rate(segments, heart_rate, now)
        if not found and (rules_version >= PHYSIOLOGY_RULES_VERSION or not fitted):
            found = carried(segments, heart_rate, now, rules_version)
    if found:
        watts, band = found["watts"], found["band"]
        low = max(floor or 0, watts - band)
        high = max(low, watts + band)
        result.update({"watts": _whole(min(max(watts, low), high)), "low": _whole(low), "high": _whole(high),
                       "heartRateWatts": _tenth(watts), "heartRateBand": _tenth(band),
                       "rides": found["rides"], "carriedFrom": found.get("carriedFrom")})
        return result
    if floor is None:
        return None
    result.update({"watts": floor, "low": floor, "high": floor})
    return result


def focus_now(found: dict | None, segments: list[dict], now: datetime) -> dict | None:
    """#748: the bike's "now" in `focus.standing` from the estimate `found` (as `estimate` returns
    it): its 20-minute equivalent with the band, the rides behind the line, the day (`carriedFrom`,
    else the newest ride with a counted segment up to `now`) and whether it is recent. None while
    the heart rate doesn't place the FTP."""
    if not found or found.get("heartRateWatts") is None:
        return None
    carried_from = found.get("carriedFrom")
    day = carried_from or max((segment["date"] for segment in segments if segment["date"] <= now), default=None)
    if day is None:
        return None
    share = THRESHOLD_SHARE_OF_TWENTY_MINUTES
    return {"watts": found["watts"] / share, "band": (found["high"] - found["low"]) / 2 / share,
            "sessions": found["rides"], "day": day, "recent": carried_from is None}
