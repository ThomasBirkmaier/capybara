import Foundation
import SwiftData

/// A periodized strength-training plan: the top of the Block → Cycle → Day → Exercise tree.
///
/// Belongs to one `AthleteProfile` (inverse of `AthleteProfile.blocks`, a `.cascade` to-many, so
/// deleting the profile deletes its blocks). Blocks are still fetched unpredicated and filtered by
/// `profile?.id` (never a `@Query` predicate on the optional relationship); the downward hierarchy
/// uses explicit cascading inverses so deleting a block removes its cycles/days/exercises.
@Model
public final class TrainingBlock {
    public var id: UUID = UUID()
    public var name: String = ""
    public var startDate: Date = Date()
    public var createdAt: Date = Date()
    public var sortOrder: Int = 0
    public var isArchived: Bool = false
    /// Explicit block-lifecycle override, independent of `isArchived` and of day-status derivation.
    /// nil = derive from completion (`BlockProgress.isCompleted`); true = manually/kept closed
    /// (under "Earlier blocks"); false = manually reopened, kept open even when fully logged.
    /// Set only by the manual Close / Reopen actions. See `BlockLifecycle`.
    public var isClosed: Bool?
    /// Issue #574: `false` = a draft, still being planned; it never starts by itself, whatever its
    /// dates. `true` = scheduled: it waits for its first day and runs from then on. The app's form
    /// and "Repeat block" create drafts ("Schedule block" writes `true`, "Back to draft" `false`);
    /// a Claude plan arrives scheduled. The default keeps every block stored before #574 (and
    /// before the flag existed) scheduled, so a running block keeps running. See `BlockLifecycle`.
    public var isPlanningFinished: Bool = true
    /// Issue #464: the plain "Free rides" container that holds rides started from the Ride tab
    /// while no block was running. Created closed, so it lives in History.
    public var holdsFreeRides: Bool = false
    /// Issue #412: the closed block this one repeats ("Repeat block"); nil for every other block.
    /// Kept as a plain id so deleting the earlier block never touches this one.
    public var repeatedFromBlockId: UUID?
    /// Calendar weekday components (1 = Sunday ... 7 = Saturday), comma-separated for SwiftData.
    var defaultTrainingWeekdaysRawValue: String = ""

    /// The main-lift 1RMs (exercise `Exercise.id` → kg) that were valid when this block was
    /// *created*, frozen so the whole block keeps planning against them. A later 1RM change
    /// therefore never re-scales the running block — only the *next* block bakes the newer value.
    /// Serialized JSON (`[UUID: Double]`), read/written through `plannedOneRepMaxes`; nil/empty ⇒
    /// no pin → `OneRepMax.effective` falls back to the date-resolved snapshot.
    var plannedOneRepMaxesData: Data?

    /// Owning profile — inverse of AthleteProfile.blocks (.cascade).
    public var profile: AthleteProfile?

    @Relationship(deleteRule: .cascade, inverse: \TrainingCycle.block)
    var cycles: [TrainingCycle] = []

    /// Memoization for `plannedOneRepMaxes`, keyed on `plannedOneRepMaxesData` — see
    /// `DecodeCache`. Internal (not `private`) so the issue #320 regression tests can assert on
    /// `decodeCount` via `@testable import`.
    @Transient var plannedOneRepMaxesCache = DecodeCache<[UUID: Double]>()

    public init() {}

    /// Typed view of `plannedOneRepMaxesData`: exercise id → planned 1RM (kg). Decodes once per
    /// distinct backing blob (see `DecodeCache`) rather than on every read.
    public var plannedOneRepMaxes: [UUID: Double] {
        get {
            plannedOneRepMaxesCache.resolve(plannedOneRepMaxesData, fallback: [:]) {
                try? JSONDecoder().decode([UUID: Double].self, from: $0)
            }
        }
        set {
            plannedOneRepMaxesData = newValue.isEmpty
                ? nil : StoredJSON.encode(newValue, keeping: plannedOneRepMaxesData)
        }
    }

    public var sortedCycles: [TrainingCycle] {
        cycles.sorted { $0.sortOrder < $1.sortOrder }
    }

    /// All days across all cycles, in cycle-then-day order.
    public var allDays: [TrainingDay] {
        sortedCycles.flatMap(\.sortedDays)
    }

    public var defaultTrainingWeekdays: [Int] {
        get { TrainingWeekdaySchedule.decode(defaultTrainingWeekdaysRawValue) }
        set { defaultTrainingWeekdaysRawValue = TrainingWeekdaySchedule.encode(newValue) }
    }
}

/// Encoding + date maths for a block's default training weekdays (calendar components 1...7).
nonisolated public enum TrainingWeekdaySchedule {
    public static let defaultWeekdays = [2, 4, 6]

    public static func decode(_ rawValue: String) -> [Int] {
        normalized(rawValue.split(separator: ",").compactMap { Int($0) })
    }

    public static func encode(_ weekdays: [Int]) -> String {
        normalized(weekdays).map(String.init).joined(separator: ",")
    }

    public static func normalized(_ weekdays: [Int]) -> [Int] {
        Array(Set(weekdays.filter { (1...7).contains($0) })).sorted()
    }

    public static func dates(
        count: Int,
        startingAt start: Date,
        weekdays: [Int],
        calendar: Calendar = .current
    ) -> [Date] {
        guard count > 0 else { return [] }
        let normalizedWeekdays = normalized(weekdays)
        var result: [Date] = []
        var cursor = calendar.startOfDay(for: start)

        while result.count < count {
            if normalizedWeekdays.isEmpty || normalizedWeekdays.contains(calendar.component(.weekday, from: cursor)) {
                result.append(cursor)
            }
            cursor = calendar.date(byAdding: .day, value: 1, to: cursor) ?? cursor
        }

        return result
    }

    /// The Monday on or before `date` (start of that date's Monday-anchored week),
    /// normalised to startOfDay. Blocks begin on Mondays; used to snap the start-date picker.
    public static func mondayOfWeek(for date: Date, calendar: Calendar = .current) -> Date {
        var mondayCalendar = calendar
        mondayCalendar.firstWeekday = 2
        return mondayCalendar.dateInterval(of: .weekOfYear, for: date)?.start
            ?? mondayCalendar.startOfDay(for: date)
    }
}
