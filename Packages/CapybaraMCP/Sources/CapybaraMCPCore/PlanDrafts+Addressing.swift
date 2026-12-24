import CapybaraTraining
import Foundation

/// Issue #1140: the days of a draft, so Claude names a day by its date and kind (or a revision's
/// day by its id) instead of by its place in the plan, and an error says which day a pointer hit.
/// A block plan's days are `/weeks/i/days/j`, a revision's (and a week plan's) `/days/j`.
struct DraftDays {

    /// One day of the draft where it stands.
    struct Entry {
        var pointer: String
        /// The block plan's week; nil for a plan of days.
        var weekIndex: Int?
        var day: JSONValue
        /// The calendar day, `yyyy-MM-dd`: as written (the first 10 characters, as the plan decoder
        /// reads them), else the export's for a day that keeps its date.
        var date: String?
        var isRide: Bool
        var dayId: String?
    }

    /// What the export knows of a day a revision names by its id.
    struct ExportDay {
        var date: String
        var isRide: Bool
    }

    static let missingFromRevision = """
        The day isn't in this revision; load_block loads every open day, or append it from plan_days.
        """

    let plan: JSONValue
    /// By upper-case `dayId`.
    let exportDays: [String: ExportDay]

    init(_ plan: JSONValue, exportDays: [String: ExportDay] = [:]) {
        self.plan = plan
        self.exportDays = exportDays
    }

    /// The export's days by upper-case id, with their calendar day and kind.
    static func exportDays(_ data: ExchangeData?, calendar: Calendar) -> [String: ExportDay] {
        var days: [String: ExportDay] = [:]
        for block in data?.blocks ?? [] {
            for day in block.cycles.flatMap(\.days) {
                days[day.id.uuidString.uppercased()] = ExportDay(
                    date: ExchangeDates.day(day.date, calendar: calendar), isRide: ExchangeData.isRide(day)
                )
            }
        }
        return days
    }

    var isBlockPlan: Bool {
        if case .array? = plan["weeks"] { return true }
        return false
    }

    var entries: [Entry] {
        if case .array(let weeks)? = plan["weeks"] {
            return weeks.enumerated().flatMap { index, week -> [Entry] in
                guard case .array(let days)? = week["days"] else { return [] }
                return days.enumerated().map { position, day in
                    entry(day, pointer: "/weeks/\(index)/days/\(position)", week: index)
                }
            }
        }
        guard case .array(let days)? = plan["days"] else { return [] }
        return days.enumerated().map { position, day in entry(day, pointer: "/days/\(position)", week: nil) }
    }

    func entry(at pointer: String) -> Entry? {
        entries.first { $0.pointer == pointer }
    }

    private func entry(_ day: JSONValue, pointer: String, week: Int?) -> Entry {
        let id = day["dayId"]?.stringValue
        let known = id.flatMap { exportDays[$0.uppercased()] }
        let written = day["date"]?.stringValue.map { String($0.prefix(10)) }
        return Entry(
            pointer: pointer, weekIndex: week, day: day, date: written ?? known?.date,
            isRide: Self.isRide(day) ?? known?.isRide ?? false, dayId: id
        )
    }

    /// A ride by its session type or its ride, strength by its exercises; nil for a day that says
    /// neither (a revision's day that only moves or gets a note).
    static func isRide(_ day: JSONValue) -> Bool? {
        if let type = day["sessionType"]?.stringValue { return type == "cycling" }
        if let cycling = day["cycling"], !cycling.isNull { return true }
        if let exercises = day["exercises"], !exercises.isNull { return false }
        return nil
    }

    /// `sessionType` as a kind: true for a ride (`cycling`, also `ride`), false for strength.
    static func rideKind(_ value: String?) throws(ExchangeError) -> Bool? {
        guard let value, !value.isEmpty else { return nil }
        switch value.lowercased() {
        case "strength": return false
        case "cycling", "ride": return true
        default: throw ExchangeError("sessionType \"\(value)\" is neither strength nor cycling.")
        }
    }

    // MARK: - Finding a day

    /// The pointer of the one day `dayId` names, or the one on `date` (of `sessionType`).
    func locate(date: String?, sessionType: String?, dayId: String?) throws(ExchangeError) -> String {
        let all = entries
        if let dayId, !dayId.isEmpty {
            if let found = all.first(where: { $0.dayId?.uppercased() == dayId.uppercased() }) { return found.pointer }
            throw ExchangeError(isBlockPlan
                ? "A block plan's days have no dayId; name the day by its date."
                : "Day \(dayId) isn't in this draft. " + Self.missingFromRevision)
        }
        guard let date, ExchangeDates.parseDay(date) != nil else {
            throw ExchangeError("\"date\" must be a day like 2026-12-12.")
        }
        let ride = try Self.rideKind(sessionType)
        let onDate = all.filter { $0.date == date }
        let matches = ride.map { kind in onDate.filter { $0.isRide == kind } } ?? onDate
        if matches.count == 1, let match = matches.first { return match.pointer }
        guard matches.isEmpty else {
            throw ExchangeError("""
                \(matches.count) days on \(date): \(matches.map(Self.label).joined(separator: ", ")). \
                Pass sessionType (strength or cycling).
                """)
        }
        var text = "No \(ride.map { $0 ? "ride" : "strength day" } ?? "day") on \(date) in this draft."
        if !onDate.isEmpty { text += " On that date: " + onDate.map(Self.label).joined(separator: ", ") + "." }
        if !isBlockPlan { text += " " + Self.missingFromRevision }
        throw ExchangeError(text)
    }

    private static func label(_ entry: Entry) -> String {
        "\(entry.pointer) (\(entry.isRide ? "ride" : "strength"))"
    }

    /// The pointer of the day `pointer` goes into (`/weeks/i/days/j` or `/days/j`); nil for one
    /// that names no single day (a week, the block, an append with `-`).
    static func dayPointer(of pointer: String) -> String? {
        let tokens = pointer.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map(String.init)
        if tokens.count >= 4, tokens[0] == "weeks", isIndex(tokens[1]), tokens[2] == "days", isIndex(tokens[3]) {
            return "/weeks/\(tokens[1])/days/\(tokens[3])"
        }
        if tokens.count >= 2, tokens[0] == "days", isIndex(tokens[1]) {
            return "/days/\(tokens[1])"
        }
        return nil
    }

    static func isIndex(_ token: String) -> Bool {
        !token.isEmpty && token.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// The value at the JSON Pointer `pointer` in `plan`.
    static func value(at pointer: String, in plan: JSONValue) throws(ExchangeError) -> JSONValue {
        guard pointer.isEmpty || pointer.hasPrefix("/") else {
            throw ExchangeError("Path \"\(pointer)\" must be a JSON Pointer starting with \"/\", e.g. /weeks/0/name.")
        }
        var current = plan
        for raw in pointer.split(separator: "/", omittingEmptySubsequences: false).dropFirst() {
            let token = String(raw).replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
            switch current {
            case .object(let members):
                guard let next = members[token] else { throw ExchangeError("The draft has no \(pointer).") }
                current = next
            case .array(let items):
                guard isIndex(token), let index = Int(token), items.indices.contains(index) else {
                    throw ExchangeError("\(pointer): \"\(token)\" is no index of its \(items.count) items.")
                }
                current = items[index]
            default:
                throw ExchangeError("\(pointer) goes into a value that holds no members.")
            }
        }
        return current
    }

    // MARK: - Naming a day

    /// "/weeks/0/days/2 is the ride 'Threshold 3 × 8' on 2026-12-12; the strength day of that date
    /// is /weeks/0/days/1 (Squat, Bench Press)" for the day `pointer` goes into; nil outside a day.
    func describe(_ pointer: String, data: ExchangeData?) -> String? {
        guard let dayPointer = Self.dayPointer(of: pointer), let entry = entry(at: dayPointer) else { return nil }
        var text = "\(entry.pointer) is the \(entry.isRide ? "ride" : "strength day") '\(name(entry, data: data))'"
        guard let date = entry.date else { return text }
        text += " on \(date)"
        for other in entries where other.date == date && other.pointer != entry.pointer {
            text += "; the \(other.isRide ? "ride" : "strength day") of that date is \(other.pointer) "
                + "(\(name(other, data: data)))"
        }
        return text
    }

    /// A ride's name or template, a strength day's main lifts and variations (else every exercise).
    func name(_ entry: Entry, data: ExchangeData?) -> String {
        if entry.isRide {
            let cycling = entry.day["cycling"]
            let name = cycling?["name"]?.stringValue ?? ""
            return name.isEmpty ? cycling?["templateId"]?.stringValue ?? "ride" : name
        }
        guard case .array(let slots)? = entry.day["exercises"] else { return "exercises as planned" }
        let exercises = slots.map { slot in exerciseName(slot, data: data) }
        let lifts = exercises.filter { $0.isLift }.map { $0.name }
        let names = lifts.isEmpty ? exercises.map { $0.name } : lifts
        return names.isEmpty ? "Strength" : PlanContext.unique(names).joined(separator: ", ")
    }

    private func exerciseName(_ slot: JSONValue, data: ExchangeData?) -> (name: String, isLift: Bool) {
        if let id = slot["exerciseId"]?.stringValue.flatMap(UUID.init(uuidString:)),
           let exercise = data?.exercise(id: id) {
            return (exercise.name, exercise.kind == .mainLift || exercise.kind == .variation)
        }
        if let key = slot["newExerciseKey"]?.stringValue, case .array(let new)? = plan["newExercises"],
           let definition = new.first(where: { $0["key"]?.stringValue == key }) {
            let kind = definition["kind"]?.stringValue
            return (definition["name"]?.stringValue ?? key, kind == "main_lift" || kind == "variation")
        }
        return (slot["exerciseId"]?.stringValue ?? "exercise", false)
    }
}
