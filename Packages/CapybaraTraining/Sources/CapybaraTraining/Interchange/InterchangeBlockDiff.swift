import Foundation

/// What a plan that replaces a block (issue #720) changes, old against new, for the preview:
/// per week and day the exercises added, removed or changed (sets × reps @ RPE, kg, note), a
/// changed day note or ride, days that come or go, and the start 1RMs that change. Pure; days
/// pair up by calendar day and kind within their week, exercises by name within their day.
nonisolated public struct InterchangeBlockDiff: Equatable, Sendable {
    nonisolated public enum Change: String, Equatable, Sendable {
        case added
        case removed
        case changed
        case unchanged
    }

    nonisolated public struct ExerciseChange: Equatable, Sendable {
        public var name: String
        public var change: Change
        public var old: InterchangePlanSummary.ExerciseLine?
        public var new: InterchangePlanSummary.ExerciseLine?
    }

    nonisolated public struct DayChange: Equatable, Sendable {
        public var date: Date
        public var isRide: Bool
        public var change: Change
        public var oldNote: String?
        public var newNote: String?
        /// Only the exercises that differ.
        public var exercises: [ExerciseChange]
        public var oldRide: InterchangePlanSummary.RideLine?
        public var newRide: InterchangePlanSummary.RideLine?
        /// Issue #762: the day's date before a revision moved it; nil when it stays (and in a
        /// replaced block, whose days pair up by date).
        public var oldDate: Date?
        /// Issue #942: the plan gives the day a start time, or takes it away (`newStartMinute`
        /// nil); false when it stays.
        public var startChanged = false
        public var newStartMinute: Int?
        /// Review import 3: the same exercises in another order.
        public var orderChanged = false

        /// The day moves to another date (issue #762).
        public var movesDate: Bool { oldDate != nil }

        /// The day note differs (both days exist).
        public var noteChanged: Bool { change == .changed && oldNote != newNote }
        /// The ride differs (both days exist).
        public var rideChanged: Bool { change == .changed && isRide && oldRide != newRide }
    }

    nonisolated public struct WeekChange: Equatable, Sendable {
        /// The plan's week name, or the old one for a week that goes.
        public var name: String
        /// The old name when it differs.
        public var oldName: String?
        public var change: Change
        public var days: [DayChange]

        public var changedDays: [DayChange] { days.filter { $0.change != .unchanged } }
    }

    /// A block 1RM that comes, goes (`newKg` nil) or changes.
    nonisolated public struct OneRepMaxChange: Equatable, Sendable {
        public var name: String
        public var oldKg: Double?
        public var newKg: Double?
    }

    public var weeks: [WeekChange]
    public var oneRepMaxChanges: [OneRepMaxChange]

    /// Issue #762: changes already paired (a revision pairs its days by id).
    init(weeks: [WeekChange], oneRepMaxChanges: [OneRepMaxChange] = []) {
        self.weeks = weeks
        self.oneRepMaxChanges = oneRepMaxChanges
    }

    public var hasChanges: Bool {
        !oneRepMaxChanges.isEmpty || weeks.contains { $0.change != .unchanged }
    }

    /// `old` is the block as it is; `new` the plan's weeks as the summary shows them, whose first
    /// day gets `blockNote` in front of its own note, as the import writes it. `oneRepMaxes` are
    /// the block 1RMs the import freezes (the 1RMs valid at the new start plus the plan's start
    /// 1RMs), `newLiftOneRepMaxes` the start 1RMs of lifts the plan creates; `names` names the ids.
    public init(
        old: InterchangePlanLibrary.BlockContent, new: [InterchangePlanSummary.WeekLine],
        blockNote: String, oneRepMaxes: [UUID: Double],
        newLiftOneRepMaxes: [(name: String, valueKg: Double)] = [], names: [UUID: String] = [:],
        calendar: Calendar = .current
    ) {
        var newWeeks = new
        if let firstWeek = newWeeks.indices.first, let firstDay = newWeeks[firstWeek].days.indices.first {
            let note = newWeeks[firstWeek].days[firstDay].note
            newWeeks[firstWeek].days[firstDay].note = Self.joined(blockNote, note)
        }
        let count = max(old.weeks.count, newWeeks.count)
        weeks = (0..<count).map { index in
            let oldWeek = index < old.weeks.count ? old.weeks[index] : nil
            let newWeek = index < newWeeks.count ? newWeeks[index] : nil
            return Self.week(old: oldWeek, new: newWeek, calendar: calendar)
        }
        let ids = Set(old.oneRepMaxes.keys).union(oneRepMaxes.keys)
        var changes: [OneRepMaxChange] = ids.compactMap { id in
            let before = old.oneRepMaxes[id]
            let after = oneRepMaxes[id]
            if let before, let after, abs(before - after) < 0.001 { return nil }
            return OneRepMaxChange(name: names[id] ?? id.uuidString, oldKg: before, newKg: after)
        }
        changes.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        oneRepMaxChanges = changes + newLiftOneRepMaxes.map {
            OneRepMaxChange(name: $0.name, oldKg: nil, newKg: $0.valueKg)
        }
    }

    /// The block note in front of the day's note, as `InterchangePlanImporter.dayNote`.
    static func joined(_ blockNote: String, _ note: String) -> String {
        [blockNote, note]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    private static func week(
        old: InterchangePlanSummary.WeekLine?, new: InterchangePlanSummary.WeekLine?, calendar: Calendar
    ) -> WeekChange {
        guard let new else {
            let days = (old?.days ?? []).map { removed($0) }
            return WeekChange(name: old?.name ?? "", oldName: nil, change: .removed, days: days)
        }
        guard let old else {
            return WeekChange(name: new.name, oldName: nil, change: .added, days: new.days.map { added($0) })
        }
        var remaining = old.days
        var days: [DayChange] = new.days.map { day in
            let key = calendar.startOfDay(for: day.date)
            guard let index = remaining.firstIndex(where: {
                calendar.startOfDay(for: $0.date) == key && ($0.ride != nil) == (day.ride != nil)
            }) else { return added(day) }
            return compared(old: remaining.remove(at: index), new: day)
        }
        days += remaining.map { removed($0) }
        days.sort { lhs, rhs in
            let left = calendar.startOfDay(for: lhs.date)
            let right = calendar.startOfDay(for: rhs.date)
            return left != right ? left < right : !lhs.isRide && rhs.isRide
        }
        let renamed = old.name != new.name ? old.name : nil
        let change: Change = renamed == nil && days.allSatisfy { $0.change == .unchanged } ? .unchanged : .changed
        return WeekChange(name: new.name, oldName: renamed, change: change, days: days)
    }

    static func added(_ day: InterchangePlanSummary.DayLine) -> DayChange {
        DayChange(
            date: day.date, isRide: day.ride != nil, change: .added, oldNote: nil, newNote: day.note,
            exercises: day.exercises.map { ExerciseChange(name: $0.name, change: .added, old: nil, new: $0) },
            oldRide: nil, newRide: day.ride, startChanged: day.startMinute != nil, newStartMinute: day.startMinute
        )
    }

    static func removed(_ day: InterchangePlanSummary.DayLine) -> DayChange {
        DayChange(
            date: day.date, isRide: day.ride != nil, change: .removed, oldNote: day.note, newNote: nil,
            exercises: day.exercises.map { ExerciseChange(name: $0.name, change: .removed, old: $0, new: nil) },
            oldRide: day.ride, newRide: nil
        )
    }

    static func compared(
        old: InterchangePlanSummary.DayLine, new: InterchangePlanSummary.DayLine
    ) -> DayChange {
        var remaining = old.exercises
        var exercises: [ExerciseChange] = []
        for line in new.exercises {
            let key = InterchangePlanLibrary.normalizedName(line.name)
            guard let index = remaining.firstIndex(where: { InterchangePlanLibrary.normalizedName($0.name) == key })
            else {
                exercises.append(ExerciseChange(name: line.name, change: .added, old: nil, new: line))
                continue
            }
            let before = remaining.remove(at: index)
            if before.setGroups != line.setGroups || before.note != line.note {
                exercises.append(ExerciseChange(name: line.name, change: .changed, old: before, new: line))
            }
        }
        exercises += remaining.map { ExerciseChange(name: $0.name, change: .removed, old: $0, new: nil) }
        let startChanged = old.startMinute != new.startMinute
        // Review import 3: a revision that only reorders the exercises changes the day too, and says so.
        let orderChanged = exercises.isEmpty
            && old.exercises.map { InterchangePlanLibrary.normalizedName($0.name) }
                != new.exercises.map { InterchangePlanLibrary.normalizedName($0.name) }
        let same = exercises.isEmpty && !orderChanged && old.note == new.note && old.ride == new.ride && !startChanged
        return DayChange(
            date: new.date, isRide: new.ride != nil, change: same ? .unchanged : .changed,
            oldNote: old.note, newNote: new.note, exercises: exercises, oldRide: old.ride, newRide: new.ride,
            startChanged: startChanged, newStartMinute: new.startMinute, orderChanged: orderChanged
        )
    }
}

// MARK: - Ride text (review import 3)

nonisolated extension InterchangeBlockDiff {
    /// One ride as the preview names it: "Threshold 3 × 8 · 52 min · 248 W", the watts being the
    /// highest ERG target (`RideTargetCheck.peakWatts`), left out for a ride without one.
    /// `unnamed` stands in for a ride without a name, `minutes` formats its length.
    public static func rideText(
        _ ride: InterchangePlanSummary.RideLine, unnamed: String, minutes: (Int) -> String
    ) -> String {
        let name = ride.name.isEmpty ? unnamed : ride.name
        var parts = [name, minutes(ride.totalSeconds)]
        if let watts = RideTargetCheck.peakWatts(ride.segments) { parts.append("\(watts) W") }
        return parts.joined(separator: " · ")
    }

    /// A day's ride old → new, or the one that is there. Two rides that read the same although
    /// their segments differ (other targets below the peak, another structure) end in
    /// "segments changed", so a change never reads like none.
    public static func rideChangeText(
        old: InterchangePlanSummary.RideLine?, new: InterchangePlanSummary.RideLine?, unnamed: String,
        minutes: (Int) -> String
    ) -> String {
        let before = old.map { rideText($0, unnamed: unnamed, minutes: minutes) }
        let after = new.map { rideText($0, unnamed: unnamed, minutes: minutes) }
        switch (before, after) {
        case let (before?, after?):
            guard before != after || old == new else { return "\(before) → \(after) · segments changed" }
            return before == after ? before : "\(before) → \(after)"
        case let (before?, nil): return before
        case let (nil, after?): return after
        case (nil, nil): return ""
        }
    }
}
