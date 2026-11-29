"""Minimal FIT reader, written from the public FIT protocol description.

Only what the recalculation needs: the per-second `record` messages (time, power,
heart rate, cadence, speed, distance, altitude, position) and the `session` summary.
Developer fields are skipped, unknown messages ignored.
"""

from __future__ import annotations

import struct
from dataclasses import dataclass, field

FIT_EPOCH_OFFSET = 631065600  # seconds between 1970-01-01 and 1989-12-31 (UTC)

# base type number -> (struct code, size, invalid value)
_BASE_TYPES = {
    0x00: ("B", 1, 0xFF),  # enum
    0x01: ("b", 1, 0x7F),
    0x02: ("B", 1, 0xFF),
    0x03: ("h", 2, 0x7FFF),
    0x04: ("H", 2, 0xFFFF),
    0x05: ("i", 4, 0x7FFFFFFF),
    0x06: ("I", 4, 0xFFFFFFFF),
    0x07: (None, 1, None),  # string
    0x08: ("f", 4, None),
    0x09: ("d", 8, None),
    0x0A: ("B", 1, 0x00),  # uint8z
    0x0B: ("H", 2, 0x0000),
    0x0C: ("I", 4, 0x00000000),
    0x0D: (None, 1, None),  # byte array
    0x0E: ("q", 8, 0x7FFFFFFFFFFFFFFF),
    0x0F: ("Q", 8, 0xFFFFFFFFFFFFFFFF),
    0x10: ("Q", 8, 0x0000000000000000),
}

MESSAGE_RECORD = 20
MESSAGE_SESSION = 18
MESSAGE_LAP = 19
MESSAGE_EVENT = 21
MESSAGE_SPORT = 12


@dataclass
class FitFile:
    records: list[dict] = field(default_factory=list)   # raw field number -> value
    sessions: list[dict] = field(default_factory=list)
    laps: list[dict] = field(default_factory=list)
    events: list[dict] = field(default_factory=list)


def parse(data: bytes) -> FitFile:
    result = FitFile()
    offset = 0
    # A file may hold several chained FIT files; read them all.
    while offset + 12 <= len(data):
        header_size = data[offset]
        if header_size < 12 or data[offset + 8:offset + 12] != b".FIT":
            break
        data_size = struct.unpack_from("<I", data, offset + 4)[0]
        start = offset + header_size
        end = min(start + data_size, len(data))
        _parse_records(data, start, end, result)
        offset = end + 2  # trailing CRC
    return result


def _parse_records(data: bytes, pos: int, end: int, out: FitFile) -> None:
    definitions: dict[int, tuple] = {}
    last_timestamp = None
    while pos < end:
        header = data[pos]
        pos += 1
        compressed = header & 0x80
        if compressed:
            local = (header >> 5) & 0x03
            time_offset = header & 0x1F
        else:
            local = header & 0x0F
            if header & 0x40:  # definition message
                has_developer = header & 0x20
                big_endian = data[pos + 1] == 1
                endian = ">" if big_endian else "<"
                global_number = struct.unpack_from(endian + "H", data, pos + 2)[0]
                count = data[pos + 4]
                pos += 5
                fields = []
                for _ in range(count):
                    fields.append((data[pos], data[pos + 1], data[pos + 2] & 0x1F))
                    pos += 3
                developer_bytes = 0
                if has_developer:
                    developer_count = data[pos]
                    pos += 1
                    for _ in range(developer_count):
                        developer_bytes += data[pos + 1]
                        pos += 3
                definitions[local] = (global_number, endian, fields, developer_bytes)
                continue
        definition = definitions.get(local)
        if definition is None:
            raise ValueError("FIT data message without definition")
        global_number, endian, fields, developer_bytes = definition
        values: dict[int, object] = {}
        for number, size, base in fields:
            code, base_size, invalid = _BASE_TYPES.get(base, (None, 1, None))
            raw = data[pos:pos + size]
            pos += size
            if code is None or size < base_size:
                continue
            value = struct.unpack_from(endian + code, raw, 0)[0]  # first element of an array
            if invalid is not None and value == invalid:
                continue
            values[number] = value
        pos += developer_bytes
        if compressed and last_timestamp is not None:
            # 5-bit rolling offset relative to the last full timestamp
            stamp = (last_timestamp & ~0x1F) | time_offset
            if time_offset < (last_timestamp & 0x1F):
                stamp += 0x20
            values[253] = stamp
        if 253 in values:
            last_timestamp = values[253]
        if global_number == MESSAGE_RECORD:
            out.records.append(values)
        elif global_number == MESSAGE_SESSION:
            out.sessions.append(values)
        elif global_number == MESSAGE_LAP:
            out.laps.append(values)
        elif global_number == MESSAGE_EVENT:
            out.events.append(values)


def unix_time(fit_timestamp: int) -> int:
    return fit_timestamp + FIT_EPOCH_OFFSET
