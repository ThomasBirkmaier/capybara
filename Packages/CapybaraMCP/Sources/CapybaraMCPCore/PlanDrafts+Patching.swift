import CapybaraTraining
import Foundation

/// Issue #1140: `patch_plan`'s changes, applied in order. A change names its place by a JSON
/// Pointer into the plan, or by a day (`date` with `sessionType`, or a revision's `dayId`) and a
/// pointer relative to that day. A change that fails is named with the day it lies in, and the
/// next one is applied all the same, so one answer lists every mistake; with any, nothing changes.
struct DraftPatch {

    struct Result {
        var plan: JSONValue
        /// The calendar days the changes touched, before and after them; nil when one touched more
        /// than days and weeks (the block, exercises, templates), which needs the whole summary.
        var dates: Set<String>?
        /// The names of the block plan's weeks the changes touched.
        var weekNames: Set<String>
    }

    /// What one change touched.
    private struct Touched {
        var dates: Set<String> = []
        var weekNames: Set<String> = []
        var whole = false
    }

    let exportDays: [String: DraftDays.ExportDay]
    let data: ExchangeData?
    /// A revision `load_block` loaded: a day goes only by `"remove": true`, never out of the array.
    let loaded: Bool

    func apply(_ changes: [JSONValue], to start: JSONValue, draftId: String) throws(ExchangeError) -> Result {
        var plan = start
        var failures: [String] = []
        var touched = Touched()
        for (offset, change) in changes.enumerated() {
            var pointer = change["path"]?.stringValue ?? ""
            do {
                pointer = try resolve(change, in: plan)
                let step = try applyChange(change, at: pointer, to: plan)
                plan = step.plan
                touched.dates.formUnion(step.touched.dates)
                touched.weekNames.formUnion(step.touched.weekNames)
                touched.whole = touched.whole || step.touched.whole
            } catch {
                var line = "\(offset + 1). \(pointer.isEmpty ? "(no path)" : pointer): \(error.message)"
                if let context = DraftDays(plan, exportDays: exportDays).describe(pointer, data: data) {
                    line += " [\(context)]"
                }
                failures.append(line)
            }
        }
        guard failures.isEmpty else {
            throw ExchangeError("""
                \(failures.count) of \(changes.count) changes failed:
                \(failures.joined(separator: "\n"))
                Nothing was changed; draft \(draftId) stays as it was. A later failure may follow from an \
                earlier one.
                """)
        }
        return Result(plan: plan, dates: touched.whole ? nil : touched.dates, weekNames: touched.weekNames)
    }

    /// The change's pointer into the whole plan: its `path` as it is, or below the day it names.
    private func resolve(_ change: JSONValue, in plan: JSONValue) throws(ExchangeError) -> String {
        guard case .object = change else {
            throw ExchangeError("A change is an object with path, op and value (and date or dayId for a day).")
        }
        guard let path = change["path"]?.stringValue else {
            throw ExchangeError("Every change needs a \"path\" (a JSON Pointer).")
        }
        let date = change["date"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        let dayId = change["dayId"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        guard date != nil || dayId != nil else {
            if change["sessionType"]?.stringValue?.isEmpty == false {
                throw ExchangeError("\"sessionType\" goes with \"date\": name the day by its date and kind.")
            }
            return path
        }
        guard path.isEmpty || path.hasPrefix("/") else {
            throw ExchangeError("""
                With date or dayId, path is relative to that day: "" for the whole day or e.g. /note, \
                /exercises/0/sets/1/rpe.
                """)
        }
        let day = try DraftDays(plan, exportDays: exportDays)
            .locate(date: date, sessionType: change["sessionType"]?.stringValue, dayId: dayId)
        return day + path
    }

    private func applyChange(
        _ change: JSONValue, at pointer: String, to plan: JSONValue
    ) throws(ExchangeError) -> (plan: JSONValue, touched: Touched) {
        let opName = change["op"]?.stringValue ?? "set"
        guard let operation = JSONValue.PatchOperation(rawValue: opName) else {
            throw ExchangeError("Unknown op \"\(opName)\": use set, insert or remove.")
        }
        if loaded, operation == .remove, DraftDays.dayPointer(of: pointer) == pointer {
            throw ExchangeError("""
                A loaded revision deletes a day only by its flag: set \(pointer)/remove to true \
                (or path /remove with its date or dayId).
                """)
        }
        let patched = try plan.patched(pointer, operation: operation, value: change["value"])
        let touched = Self.touched(
            pointer, operation: operation,
            before: DraftDays(plan, exportDays: exportDays), after: DraftDays(patched, exportDays: exportDays)
        )
        return (patched, touched)
    }

    /// The days a change at `pointer` touched: the day it goes into, before and after (an inserted
    /// day only after, a removed one only before); a week's every day for a change of the week; the
    /// whole plan for anything else.
    private static func touched(
        _ pointer: String, operation: JSONValue.PatchOperation, before: DraftDays, after: DraftDays
    ) -> Touched {
        let tokens = pointer.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map(String.init)
        guard let first = tokens.first, first == "weeks" || first == "days", tokens.count >= 2 else {
            return Touched(whole: true)
        }
        var entries: [DraftDays.Entry] = []
        if let day = DraftDays.dayPointer(of: pointer) {
            let isDay = tokens.count == (first == "weeks" ? 4 : 2)
            if !(isDay && operation == .insert), let old = before.entry(at: day) { entries.append(old) }
            if !(isDay && operation == .remove), let new = after.entry(at: day) { entries.append(new) }
        } else if first == "weeks", DraftDays.isIndex(tokens[1]), let week = Int(tokens[1]) {
            entries = before.entries.filter { $0.weekIndex == week } + after.entries.filter { $0.weekIndex == week }
        } else if first == "days", tokens.count == 2, tokens[1] == "-", let appended = after.entries.last {
            entries = [appended]
        } else {
            return Touched(whole: true)
        }
        var touched = Touched()
        for entry in entries {
            if let date = entry.date { touched.dates.insert(date) }
            if let week = entry.weekIndex { touched.weekNames.insert(weekName(week, in: after.plan)) }
        }
        return touched
    }

    /// A block plan's week name as the validator names it: its own, else "W<n>".
    static func weekName(_ index: Int, in plan: JSONValue) -> String {
        guard case .array(let weeks)? = plan["weeks"], weeks.indices.contains(index) else { return "W\(index + 1)" }
        let name = weeks[index]["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "W\(index + 1)" : name
    }
}
