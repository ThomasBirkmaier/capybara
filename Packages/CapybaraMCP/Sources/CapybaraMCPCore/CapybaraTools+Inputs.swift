import CapybaraTraining
import Foundation

// What the calls share: the arguments checked against the tool's schema, the athlete's notebook,
// a series' date range.
extension CapybaraTools {

    /// Review finding mcp 12: the arguments as the tool's schema declares them. An unknown name is
    /// an error that lists the known ones; a number or a flag where text is expected is taken as
    /// its text (`"week": 2`), any other wrong type is an error. A tool without a schema here takes
    /// what it gets.
    static func checkedArguments(_ arguments: JSONValue, for name: String) throws(ExchangeError) -> JSONValue {
        guard case .object(var members) = arguments,
              let tool = tools.first(where: { $0.name == name }),
              case .object(let properties)? = tool.inputSchema["properties"] else { return arguments }
        for (key, value) in members {
            guard let property = properties[key] else {
                let known = properties.keys.sorted().joined(separator: ", ")
                throw ExchangeError("\(name) has no argument \"\(key)\". Its arguments: \(known).")
            }
            guard let type = property["type"]?.stringValue, value != .null else { continue }
            switch (type, value) {
            case ("string", .string), ("boolean", .bool), ("integer", .number), ("number", .number),
                 ("array", .array), ("object", .object):
                continue
            case ("string", .number(let number)):
                // `Int(exactly:)`: a number too large for an Int stays a decimal instead of trapping.
                members[key] = .string(Int(exactly: number).map(String.init) ?? String(number))
            case ("string", .bool(let flag)):
                members[key] = .string(flag ? "true" : "false")
            case ("boolean", .string(let text)) where ["true", "false"].contains(text.lowercased()):
                members[key] = .bool(text.lowercased() == "true")
            case ("integer", .string(let text)) where Int(text) != nil:
                members[key] = .number(Double(Int(text) ?? 0))
            default:
                throw ExchangeError("\"\(key)\" of \(name) must be \(type == "integer" ? "an integer" : "a \(type)").")
            }
        }
        return .object(members)
    }

    /// The athlete's notebook for `attention` and `session_review`.
    func notebook(in target: ExchangeFolder) -> ExchangeQueries.Notebook {
        do {
            if let stored = try CoachNotesTools(folder: target, calendar: calendar).load() {
                return stored.isOwn ? .read(stored.notes) : .unreadable("it names another athlete")
            }
            return .missing
        } catch {
            // Still in iCloud, a newer format, a broken file: there is one, it just can't be used now.
            return .unreadable(error.message)
        }
    }

    /// Issue #649: without either date the last `defaultSeriesDays` up to the last planned session
    /// (so the planned weeks of a block are in), at most half a year ahead; with only `to`, the
    /// `defaultSeriesDays` before it.
    func seriesRange(
        _ arguments: JSONValue, queries: ExchangeQueries
    ) throws(ExchangeError) -> ClosedRange<Date> {
        let from = arguments["from"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        let to = arguments["to"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        if to != nil {
            return try queries.range(from: from, to: to, defaultDays: Self.defaultSeriesDays)
        }
        let today = calendar.startOfDay(for: now())
        let start = calendar.date(byAdding: .day, value: -Self.defaultSeriesDays, to: today) ?? today
        // Up to the last planned session, not a fixed half year (testing round 1: a `to` far in the
        // future read as a mistake).
        let horizon = calendar.date(byAdding: .day, value: 182, to: today) ?? today
        let lastPlanned = queries.countedDays.last { $0.day.status == .planned }?.day.date
        let end = min(horizon, max(today, lastPlanned.map { calendar.startOfDay(for: $0) } ?? today))
        return try queries.range(
            from: from ?? ExchangeDates.day(start, calendar: calendar),
            to: ExchangeDates.day(end, calendar: calendar), defaultDays: 0
        )
    }
}
