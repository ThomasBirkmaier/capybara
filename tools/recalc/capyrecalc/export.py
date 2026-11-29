"""Reads the two `capybara.export` v2 files (docs/interchange/export-v2.md) into plain values."""

from __future__ import annotations

import json
import os
from dataclasses import dataclass
from datetime import date, datetime, timezone


def parse_date(text: str) -> datetime:
    """ISO 8601 with offset, with or without milliseconds, also `Z`."""
    text = text.strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    moment = datetime.fromisoformat(text)
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=timezone.utc)
    return moment


def local_day(text: str) -> date:
    """The calendar day in the time zone the app wrote into the value."""
    return parse_date(text).date()


def rows(table: list | None, columns: list[str]) -> list[dict]:
    return [dict(zip(columns, row)) for row in (table or [])]


def _find(folder: str, name: str) -> str | None:
    for candidate in (os.path.join(folder, "Export", name), os.path.join(folder, name)):
        if os.path.isfile(candidate):
            return candidate
    return None


@dataclass
class Export:
    context: dict | None
    history: dict | None

    @classmethod
    def load(cls, folder: str) -> "Export":
        """`folder` is the exchange folder or its `Export/` subfolder."""
        loaded = []
        for name in ("capybara-context.json", "capybara-history.json"):
            path = _find(folder, name)
            if path is None:
                loaded.append(None)
                continue
            with open(path, encoding="utf-8") as handle:
                loaded.append(json.load(handle))
        if loaded[0] is None and loaded[1] is None:
            raise FileNotFoundError(f"no capybara-context.json or capybara-history.json in {folder}")
        return cls(context=loaded[0], history=loaded[1])

    @property
    def any(self) -> dict:
        return self.context or self.history or {}

    @property
    def exported_at(self) -> datetime:
        return parse_date(self.any["exportedAt"])

    @property
    def profile(self) -> dict:
        return self.any.get("profile", {})

    def columns(self, name: str) -> list[str]:
        for source in (self.context, self.history):
            if source and name in source.get("columns", {}):
                return source["columns"][name]
        return []

    @property
    def exercises(self) -> dict[str, dict]:
        return {row["id"]: row for row in rows(self.any.get("exercises"), self.columns("exercises"))}

    @property
    def blocks(self) -> list[dict]:
        """All blocks, oldest first; a block of the context file wins, it is the fresher one."""
        merged: dict[str, dict] = {}
        for source in (self.history, self.context):
            for block in (source or {}).get("blocks", []):
                merged[block["id"]] = block
        return sorted(merged.values(), key=lambda block: parse_date(block["startDate"]))

    @property
    def one_rep_max_history(self) -> list[dict]:
        snapshots = (self.history or {}).get("oneRepMaxHistory", [])
        columns = self.columns("oneRepMaxValues")
        return [{"effectiveDate": snapshot["effectiveDate"],
                 "values": rows(snapshot.get("values"), columns)} for snapshot in snapshots]

    @property
    def activities(self) -> list[dict]:
        """Imported activities. History has all; the context rows of the last 8 weeks win."""
        merged: dict[str, dict] = {}
        for source in (self.history, self.context):
            if not source:
                continue
            for row in rows(source.get("activities"), source.get("columns", {}).get("activities", [])):
                merged[row["id"]] = row
        return sorted(merged.values(), key=lambda row: parse_date(row["start"]))

    @property
    def load_rules(self) -> dict:
        for source in (self.context, self.history):
            if source and "trainingLoad" in source:
                return source["trainingLoad"].get("rules", {})
        return {}

    @property
    def load_sessions(self) -> list[dict]:
        merged: dict[str, dict] = {}
        for source in (self.history, self.context):
            load = (source or {}).get("trainingLoad")
            if not load:
                continue
            for row in rows(load.get("sessions"), load["columns"]["sessions"]):
                merged[row["id"]] = row
        return sorted(merged.values(), key=lambda row: parse_date(row["date"]))

    def load_table(self, name: str) -> list[dict]:
        """`weeks` or `blocks`. Since #649 the history file carries the older rows and the
        context file the recent ones; where both have a row, the context file wins."""
        key = {"weeks": "week", "blocks": "blockId"}[name]
        merged: dict[str, dict] = {}
        for source in (self.history, self.context):
            load = (source or {}).get("trainingLoad")
            if not load or name not in load:
                continue
            for row in rows(load[name], load["columns"][name]):
                merged[row[key]] = row
        return list(merged.values())

    @property
    def weekly_series(self) -> dict:
        """The weekly series of both files as one (rows as dicts are built by the caller, so
        this keeps the table shape); a week in both files is taken from the context file."""
        sources = [source["weeklySeries"] for source in (self.history, self.context)
                   if source and source.get("weeklySeries")]
        if not sources:
            return {}
        newest = sources[-1]
        result = {**newest, "lifts": {}, "rides": []}
        columns = newest.get("columns", {})

        def merge(tables: list[tuple[list, list[str]]], target: list[str]) -> list[list]:
            merged: dict[tuple, list] = {}
            for table, own in tables:
                for row in rows(table, own):
                    merged[(row["weekStart"], row["cycleId"])] = [row.get(name) for name in target]
            return [merged[key] for key in sorted(merged, key=lambda item: (parse_date(item[0]), item[1]))]

        lifts = {lift for source in sources for lift in source.get("lifts", {})}
        for lift in lifts:
            result["lifts"][lift] = merge(
                [(source.get("lifts", {}).get(lift), source.get("columns", {}).get("lifts", []))
                 for source in sources], columns.get("lifts", []))
        result["rides"] = merge(
            [(source.get("rides"), source.get("columns", {}).get("rides", [])) for source in sources],
            columns.get("rides", []))
        return result

def days_of(block: dict):
    for cycle in block.get("cycles", []):
        for day in cycle.get("days", []):
            yield cycle, day


def logged_sets(slot: dict, columns: list[str]) -> list[dict]:
    return rows(slot.get("log"), columns)


def planned_sets(slot: dict, columns: list[str]) -> list[dict]:
    return rows(slot.get("plan"), columns)
