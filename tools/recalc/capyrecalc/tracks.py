"""Reads a recorded activity (FIT, TCX or GPX, optionally gzipped) into a per-second series.

Second `n` of a series is the `n`-th second on the clock after the start, so a pause is a
run of gaps (`None`), as `docs/interchange/backup-v1.md` describes the app's own series.
"""

from __future__ import annotations

import gzip
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field
from datetime import datetime, timezone

from . import fitfile

COLUMNS = ("power", "heart_rate", "cadence", "speed", "altitude", "distance")


@dataclass
class Series:
    start: float                      # unix seconds of second 0
    power: list = field(default_factory=list)       # W
    heart_rate: list = field(default_factory=list)  # bpm
    cadence: list = field(default_factory=list)     # rpm
    speed: list = field(default_factory=list)       # m/s
    altitude: list = field(default_factory=list)    # m
    distance: list = field(default_factory=list)    # m since the start
    summary: dict = field(default_factory=dict)     # what the file itself states

    @property
    def seconds(self) -> int:
        return len(self.power)


def read(path: str) -> Series | None:
    with open(path, "rb") as handle:
        data = handle.read()
    name = path.lower()
    if name.endswith(".gz"):
        data = gzip.decompress(data)
        name = name[:-3]
    if name.endswith(".fit"):
        return from_fit(data)
    if name.endswith(".tcx"):
        return from_tcx(data)
    if name.endswith(".gpx"):
        return from_gpx(data)
    return None


def _whole(text):
    """Heart rate, cadence and power are kept as whole numbers per point, halves rounded up."""
    value = _number(text)
    return None if value is None else float(int(value + 0.5))


def _build(points: list[tuple[float, dict]], summary: dict) -> Series | None:
    """`points` are (unix time, values) in file order."""
    if not points:
        return None
    start = points[0][0]
    length = int(round(points[-1][0] - start)) + 1
    if length <= 0 or length > 48 * 3600:
        return None
    series = Series(start=start, summary=summary)
    for column in COLUMNS:
        setattr(series, column, [None] * length)
    for moment, values in points:
        index = int(round(moment - start))
        if not 0 <= index < length:
            continue
        for column in COLUMNS:
            value = values.get(column)
            if value is not None:
                getattr(series, column)[index] = value
    return series


def from_fit(data: bytes) -> Series | None:
    parsed = fitfile.parse(data)
    points = []
    for record in parsed.records:
        if 253 not in record:
            continue
        speed = record.get(73, record.get(6))
        altitude = record.get(78, record.get(2))
        points.append((fitfile.unix_time(record[253]), {
            "power": record.get(7),
            "heart_rate": record.get(3),
            "cadence": record.get(4),
            "speed": None if speed is None else speed / 1000.0,
            "altitude": None if altitude is None else altitude / 5.0 - 500.0,
            "distance": None if 5 not in record else record[5] / 100.0,
        }))
    points.sort(key=lambda point: point[0])
    summary = {}
    if parsed.sessions:
        session = parsed.sessions[0]
        scaled = {7: ("elapsed_seconds", 1000.0), 8: ("timer_seconds", 1000.0),
                  9: ("distance_m", 100.0), 11: ("kcal", 1), 16: ("avg_heart_rate", 1),
                  17: ("max_heart_rate", 1), 18: ("avg_cadence", 1), 20: ("avg_power", 1),
                  21: ("max_power", 1), 22: ("ascent_m", 1), 34: ("normalized_power", 1),
                  5: ("sport", 1), 6: ("sub_sport", 1)}
        for number, (key, scale) in scaled.items():
            if number in session:
                summary[key] = session[number] / scale if scale != 1 else session[number]
        if 2 in session:
            summary["start"] = fitfile.unix_time(session[2])
    return _build(points, summary)


def _time(text: str) -> float:
    text = text.strip().replace("Z", "+00:00")
    moment = datetime.fromisoformat(text)
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=timezone.utc)
    return moment.timestamp()


def _local(tag: str) -> str:
    return tag.rsplit("}", 1)[-1]


def _number(text):
    try:
        return float(text)
    except (TypeError, ValueError):
        return None


def from_tcx(data: bytes) -> Series | None:
    root = ET.fromstring(data.lstrip())
    points = []
    summary: dict = {}
    for lap in (element for element in root.iter() if _local(element.tag) == "Lap"):
        # The laps' own distances win over the last point's distance.
        for child in lap:
            if _local(child.tag) == "DistanceMeters" and _number(child.text) is not None:
                summary["distance_m"] = summary.get("distance_m", 0.0) + _number(child.text)
    for element in root.iter():
        if _local(element.tag) == "Calories" and element.text:
            summary["kcal"] = summary.get("kcal", 0) + (_number(element.text) or 0)
        if _local(element.tag) != "Trackpoint":
            continue
        values: dict = {}
        moment = None
        for child in element.iter():
            name = _local(child.tag)
            if name == "Time" and child.text:
                moment = _time(child.text)
            elif name == "HeartRateBpm":
                for value in child.iter():
                    if _local(value.tag) == "Value":
                        values["heart_rate"] = _whole(value.text) or None      # 0 is no reading
            elif name == "Cadence":
                values["cadence"] = _whole(child.text)
            elif name == "Watts":
                values["power"] = _whole(child.text)
            elif name == "Speed":
                values["speed"] = _number(child.text)
            elif name == "DistanceMeters":
                values["distance"] = _number(child.text)
            elif name == "AltitudeMeters":
                values["altitude"] = _number(child.text)
        if moment is not None:
            points.append((moment, values))
    points.sort(key=lambda point: point[0])
    return _build(points, summary)


def from_gpx(data: bytes) -> Series | None:
    root = ET.fromstring(data.lstrip())
    points = []
    for element in root.iter():
        if _local(element.tag) != "trkpt":
            continue
        values: dict = {}
        moment = None
        for child in element.iter():
            name = _local(child.tag)
            if name == "time" and child.text:
                moment = _time(child.text)
            elif name == "ele":
                values["altitude"] = _number(child.text)
            elif name in ("power", "PowerInWatts"):
                values["power"] = _whole(child.text)
            elif name == "hr":
                values["heart_rate"] = _whole(child.text) or None
            elif name == "cad":
                values["cadence"] = _whole(child.text)
        values["lat"] = _number(element.get("lat"))
        values["lon"] = _number(element.get("lon"))
        if moment is not None:
            points.append((moment, values))
    points.sort(key=lambda point: point[0])
    return _build(points, {})
