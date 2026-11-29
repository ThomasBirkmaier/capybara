import Foundation

/// JSON coding for the Claude exchange file (issue #441): pretty-printed, sorted keys (so an
/// unchanged graph yields a byte-identical, diff-friendly file), dates as ISO 8601 with
/// millisecond precision and an explicit time-zone offset (e.g. `2026-11-22T18:04:31.250+01:00`).
///
/// Decoding accepts ISO 8601 with or without fractional seconds and with either a `Z` or a
/// numeric offset, so a hand-written fixture (or a future reader's own output) stays readable.
nonisolated public enum InterchangeExportEncoder {

    /// Encodes `export`; dates are written in `timeZone` (the device's own zone by default — the
    /// offset keeps every value unambiguous either way).
    public static func encode(_ export: InterchangeExport, timeZone: TimeZone = .current) throws -> Data {
        try makeEncoder(timeZone: timeZone).encode(export)
    }

    /// Issue #507: the v2 files — the same date style, but no pretty-printing.
    public static func encodeCompact<T: Encodable>(_ value: T, timeZone: TimeZone = .current) throws -> Data {
        let encoder = makeEncoder(timeZone: timeZone)
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    public static func decodeCompact<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try makeDecoder().decode(type, from: data)
    }

    /// A date as the files write it — for the few dates that sit inside a table row.
    static func formatDate(_ date: Date, timeZone: TimeZone = .current) -> String {
        writable(date).formatted(dateStyle(timeZone: timeZone))
    }

    /// The date the files write for `date`: its millisecond, moved to the middle of it.
    /// `ISO8601FormatStyle` cuts the fraction off instead of rounding, and a parsed `.956` is the
    /// double just below it, so a date read from a file and written again lost a millisecond
    /// (issue #660). The microsecond of slack keeps such a value in its millisecond; any other
    /// date is cut off as before.
    static func writable(_ date: Date) -> Date {
        let milliseconds = (date.timeIntervalSinceReferenceDate * 1_000 + 0.001).rounded(.down)
        return Date(timeIntervalSinceReferenceDate: (milliseconds + 0.5) / 1_000)
    }

    public static func decode(_ data: Data) throws -> InterchangeExport {
        try makeDecoder().decode(InterchangeExport.self, from: data)
    }

    /// The configured encoder — also usable for a fragment such as one `InterchangeExport.Day`.
    static func makeEncoder(timeZone: TimeZone = .current) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let style = dateStyle(timeZone: timeZone)
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(writable(date).formatted(style))
        }
        return encoder
    }

    private static func dateStyle(timeZone: TimeZone) -> Date.ISO8601FormatStyle {
        Date.ISO8601FormatStyle(timeZoneSeparator: .colon, includingFractionalSeconds: true, timeZone: timeZone)
    }

    /// The configured decoder — also usable for a fragment such as one `InterchangeExport.Day`.
    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            guard let date = parseDate(string) else {
                throw DecodingError.dataCorruptedError(
                    in: container, debugDescription: "Not an ISO 8601 date: \(string)"
                )
            }
            return date
        }
        return decoder
    }

    /// The decoder for the plan files Claude writes (block, week and history plans, training logs).
    /// Like `makeDecoder`, except that a day's `date` names a calendar day (review M6, N10): plain
    /// `yyyy-MM-dd`, or a full ISO 8601 value whose written date counts, whatever its offset says
    /// and whatever zone the phone is in. It becomes the start of that day in `calendar`, so
    /// `2026-12-01T00:00:00+02:00` is the 1st in Berlin too, not the evening before.
    static func makePlanDecoder(calendar: Calendar = .current) -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            let isDay = decoder.codingPath.last?.stringValue == dayDateKey
            guard let date = isDay ? parseDay(string, calendar: calendar) : parseDate(string) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: isDay
                        ? "Not a day (yyyy-MM-dd or ISO 8601): \(string)" : "Not an ISO 8601 date: \(string)"
                )
            }
            return date
        }
        return decoder
    }

    /// The key of every day date in the plan formats; their other dates are timestamps.
    static let dayDateKey = "date"

    /// The calendar day `string` names, at its start in `calendar`: `yyyy-MM-dd`, or the date part of
    /// a valid ISO 8601 timestamp as written. nil for anything else, including impossible days.
    static func parseDay(_ string: String, calendar: Calendar) -> Date? {
        let text = string.trimmingCharacters(in: .whitespaces)
        guard text.count >= 10 else { return nil }
        if text.count > 10 {
            guard text[text.index(text.startIndex, offsetBy: 10)] == "T", hasValidClock(text),
                  parseDate(text) != nil else { return nil }
        }
        let parts = text.prefix(10).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day))
        else { return nil }
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return calendar.startOfDay(for: date)
    }

    /// The clock after `T` stays within the day: hour 0–23, minute 0–59, second 0–60 (leap second).
    /// The ISO 8601 parsers roll `T25:00` over into the next day instead of rejecting it.
    private static func hasValidClock(_ text: String) -> Bool {
        let digits = Array(text.dropFirst(11))
        func number(at offset: Int) -> Int? {
            guard digits.count >= offset + 2, digits[offset].isASCII, digits[offset + 1].isASCII else { return nil }
            return Int(String(digits[offset ... offset + 1]))
        }
        guard let hour = number(at: 0), hour < 24, digits.count > 2, digits[2] == ":",
              let minute = number(at: 3), minute < 60 else { return false }
        guard digits.count > 5, digits[5] == ":" else { return true }
        guard let second = number(at: 6), second <= 60 else { return false }
        return true
    }

    /// ISO 8601 with fractional seconds first, then without; `:`-separated and compact offsets
    /// alike. Falls back to `ISO8601DateFormatter` (created per call — it is not `Sendable`).
    static func parseDate(_ string: String) -> Date? {
        for separator in [Date.ISO8601FormatStyle.TimeZoneSeparator.colon, .omitted] {
            for fractional in [true, false] {
                let style = Date.ISO8601FormatStyle(
                    timeZoneSeparator: separator, includingFractionalSeconds: fractional
                )
                if let date = try? style.parse(string) { return date }
            }
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)
    }
}
