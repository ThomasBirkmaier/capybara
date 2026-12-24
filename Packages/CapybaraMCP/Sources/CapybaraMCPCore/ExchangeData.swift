import CapybaraTraining
import Foundation

/// The two export files as one read-only view: the history for everything past, the (fresher)
/// context file for the running and planned blocks. Table rows are read by the column names the
/// file lists in `columns`, never by position.
public struct ExchangeData {
    public typealias Cell = InterchangeCompactExport.Cell
    public typealias Block = InterchangeCompactExport.Block
    public typealias Cycle = InterchangeCompactExport.Cycle
    public typealias Day = InterchangeCompactExport.Day
    public typealias Slot = InterchangeCompactExport.Slot

    /// One library exercise, read from the `exercises` table.
    public struct Exercise: Equatable {
        public var id: UUID
        public var name: String
        public var kindRaw: String
        public var targetRaw: String
        public var loadRaw: String
        public var baseExerciseId: UUID?
        public var oneRepMaxFactor: Double?
        public var category: String?
        /// Muscle-group slug → share (issue #862), from the context's `muscleShares`; empty when
        /// unassigned.
        public var muscleShares: [String: Double] = [:]
        /// The stable catalog key of a built-in (`capy.exercise.…`); nil for the athlete's own.
        public var catalogKey: String?
        /// Issue #862: the systemic load per hard set as the app resolves it; nil for movement
        /// exercises and in exports written before the column.
        public var systemicLoad: Double?
        /// Issue #1075: the exercise's own weight step in kg (#510); nil = the settings' step,
        /// which the export doesn't carry.
        public var weightStepKg: Double?

        public var kind: ExerciseKind? { ExerciseKind(rawValue: kindRaw) }

        /// Issue #862: what one hard set of this exercise counts per muscle (`MuscleSetCredit`).
        public var setCredits: [MuscleGroup: Double] {
            ExchangeData.setCredits(shares: muscleShares, catalogKey: catalogKey)
        }
    }

    /// Issue #862: what one hard set counts per muscle for these shares (slug → share; unknown
    /// slugs skipped) and a built-in's catalog key (its direct muscles), by `MuscleSetCredit`.
    static func setCredits(shares: [String: Double], catalogKey: String?) -> [MuscleGroup: Double] {
        let typed = shares.reduce(into: [MuscleGroup: Double]()) { result, pair in
            guard let group = MuscleGroup(rawValue: pair.key) else { return }
            result[group, default: 0] += pair.value
        }
        return MuscleSetCredit.credits(
            shares: typed, override: ExerciseCatalog.directMuscleOverride(catalogKey: catalogKey)
        )
    }

    /// One current 1RM, read from the context's `oneRepMaxes` table.
    public struct OneRepMaxValue: Equatable {
        public var kg: Double
        public var source: String?
        public var since: Date?
    }

    public let context: InterchangeCompactExport.Context
    public let history: InterchangeCompactExport.History?
    /// Every block, oldest first: the history's, with the context's version of any block it also
    /// holds (the context is written after every save, the history only in the background).
    public let blocks: [Block]
    public let exercises: [Exercise]
    public let oneRepMaxes: [UUID: OneRepMaxValue]
    /// Issue #649: the weekly series of both files — the context holds the recent weeks, the history
    /// the older ones; where both hold a week, the (fresher) context's row wins.
    public let weeklySeries: InterchangeWeeklySeries?
    /// Issue #649: the context's training load with the history's older weeks and blocks added.
    public let trainingLoad: InterchangeTrainingLoad?
    /// Issue #734: the athlete's personal load curves (`profile.loadCurves`, only the personal
    /// ones); every other lift reads the general RPE chart.
    public let loadCurves: LoadCurves
    /// Issue #735: each variation's factor learned from its own sets (`profile.learnedFactors`),
    /// by the variation's id; empty for an older export.
    public let learnedFactors: [UUID: InterchangeExport.LearnedFactorRecord]
    /// Issue #1091: whether the export's rules know the fatigue per set
    /// (`InterchangeWeeklySeries.setFatigueRulesVersion`). An older export is read as the app that
    /// wrote it computed: every set as a fresh one, one measurement per group of equal sets.
    public let knowsSetFatigue: Bool

    public init(context: InterchangeCompactExport.Context, history: InterchangeCompactExport.History?) {
        self.context = context
        self.history = history
        let fresh = Dictionary(context.blocks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var merged = (history?.blocks ?? []).map { fresh[$0.id] ?? $0 }
        let known = Set(merged.map(\.id))
        merged += context.blocks.filter { !known.contains($0.id) }
        blocks = merged.sorted { ($0.startDate, $0.createdAt) < ($1.startDate, $1.createdAt) }
        // Keys are uuid strings; read them case-blind like every id in the file.
        let shares = Dictionary(
            context.muscleShares.map { ($0.key.uppercased(), $0.value) }, uniquingKeysWith: { first, _ in first }
        )
        exercises = Self.readExercises(context.exercises, columns: context.columns.exercises, muscleShares: shares)
        oneRepMaxes = Self.readOneRepMaxes(context.oneRepMaxes, columns: context.columns.oneRepMaxes)
        weeklySeries = Self.mergedSeries(context: context.weeklySeries, history: history?.weeklySeries)
        trainingLoad = Self.mergedLoad(context: context.trainingLoad, history: history?.trainingLoad)
        loadCurves = InterchangeExport.LoadCurveRecord.curves(context.profile.loadCurves)
        knowsSetFatigue = (context.weeklySeries?.rulesVersion ?? InterchangeWeeklySeries.currentRulesVersion)
            >= InterchangeWeeklySeries.setFatigueRulesVersion
        learnedFactors = Dictionary(
            (context.profile.learnedFactors ?? []).map { ($0.exerciseId, $0) }, uniquingKeysWith: { first, _ in first }
        )
    }

    // MARK: - Lookups

    /// The blocks without the hidden container for free rides from the Ride tab (no training block).
    public var trainingBlocks: [Block] {
        blocks.filter { $0.holdsFreeRides != true }
    }

    public func exercise(id: UUID) -> Exercise? {
        exercises.first { $0.id == id }
    }

    public func exerciseName(_ id: UUID?) -> String? {
        id.flatMap { exercise(id: $0)?.name }
    }

    /// The history file belongs to an older export run than the context file.
    public var historyLagsBehind: Bool {
        guard let history else { return true }
        if let expected = context.historyGeneration { return history.generation < expected }
        return !context.historyCurrent
    }

    public var plannedSetColumns: [String] { context.columns.plannedSets }
    public var loggedSetColumns: [String] { context.columns.loggedSets }

    // MARK: - Rows

    /// One table row with named access.
    nonisolated public struct Row {
        public let cells: [Cell]
        public let columns: [String]

        public init(cells: [Cell], columns: [String]) {
            self.cells = cells
            self.columns = columns
        }

        public func cell(_ name: String) -> Cell? {
            guard let index = columns.firstIndex(of: name), index < cells.count else { return nil }
            return cells[index]
        }

        public func double(_ name: String) -> Double? {
            switch cell(name) {
            case .int(let value): Double(value)
            case .double(let value): value
            default: nil
            }
        }

        public func int(_ name: String) -> Int? {
            double(name).map { Int($0.rounded()) }
        }

        public func string(_ name: String) -> String? {
            if case .string(let value) = cell(name) { return value }
            return nil
        }

        public func flag(_ name: String) -> Bool { int(name) == 1 }

        public func uuid(_ name: String) -> UUID? { string(name).flatMap(UUID.init(uuidString:)) }

        public func date(_ name: String) -> Date? { string(name).flatMap(ExchangeDates.parse) }
    }

    public func plannedSets(_ slot: Slot) -> [Row] {
        slot.plan.map { Row(cells: $0, columns: plannedSetColumns) }
    }

    public func loggedSets(_ slot: Slot) -> [Row] {
        (slot.log ?? []).map { Row(cells: $0, columns: loggedSetColumns) }
    }

    private static func readExercises(
        _ rows: [[Cell]], columns: [String], muscleShares: [String: [String: Double]]
    ) -> [Exercise] {
        rows.compactMap { cells in
            let row = Row(cells: cells, columns: columns)
            guard let id = row.uuid("id"), let name = row.string("name") else { return nil }
            return Exercise(
                id: id, name: name, kindRaw: row.string("kind") ?? "", targetRaw: row.string("target") ?? "",
                loadRaw: row.string("load") ?? "", baseExerciseId: row.uuid("baseExerciseId"),
                oneRepMaxFactor: row.double("oneRepMaxFactor"), category: row.string("category"),
                muscleShares: muscleShares[id.uuidString] ?? [:], catalogKey: row.string("catalogKey"),
                systemicLoad: row.double("systemicLoad"), weightStepKg: row.double("weightStepKg")
            )
        }
    }

    private static func readOneRepMaxes(_ rows: [[Cell]], columns: [String]) -> [UUID: OneRepMaxValue] {
        var result: [UUID: OneRepMaxValue] = [:]
        for cells in rows {
            let row = Row(cells: cells, columns: columns)
            guard let id = row.uuid("exerciseId"), let kg = row.double("kg") else { continue }
            result[id] = OneRepMaxValue(kg: kg, source: row.string("source"), since: row.date("since"))
        }
        return result
    }
}

// MARK: - Logged sets

extension ExchangeData {
    /// A logged set that holds a performed value (the app's `holdsRecordedValue` minus the time,
    /// which the file only carries as an offset).
    public static func isPerformed(_ set: Row) -> Bool {
        guard !set.flag("skipped") else { return false }
        return (set.double("weightKg") ?? 0) > 0 || (set.int("reps") ?? 0) > 0
            || (set.double("durationSeconds") ?? 0) > 0
    }

    /// The set's estimated 1RM by the app's rule: a loaded exercise (review finding 36: a pull-up's
    /// added weight is no 1RM), RPE ≥ 7, 1–8 reps (`OneRepMax.isReliableEstimate`), read through
    /// `exerciseId`'s load curve (issue #734); nil otherwise. With `priorSets` 0 the set reads as a
    /// fresh one, as the app shows a set's e1RM; the sets before it that day (issue #1091) give the
    /// reading the running estimate measures.
    public func reliableEstimate(_ set: Row, exerciseId: UUID?, priorSets: Int = 0) -> Double? {
        guard Self.isPerformed(set), isLoaded(exerciseId), let weight = set.double("weightKg"),
              let reps = set.int("reps"), let rpe = set.double("rpe"),
              OneRepMax.isReliableEstimate(reps: reps, rpe: rpe) else { return nil }
        let curve = curve(forExercise: exerciseId)
        let fraction = curve.fraction(reps: reps, rpe: rpe, priorSets: priorSets)
        guard weight > 0, fraction > 0 else { return nil }
        return weight / fraction
    }

    /// Whether an exercise is loaded with a weight (`SetLoad.loaded`); true for an unknown one.
    public func isLoaded(_ exerciseId: UUID?) -> Bool {
        guard let exercise = exerciseId.flatMap({ exercise(id: $0) }) else { return true }
        let load = SetLoad(rawValue: exercise.loadRaw) ?? exercise.kind.map { SetLoad.default(for: $0) } ?? .loaded
        return load == .loaded
    }

    /// The load curve an exercise's sets are read through, as in the app (`LoadCurves.curve(for:)`):
    /// a main lift's own, a variation's base lift's, else the general chart.
    public func curve(forExercise id: UUID?) -> LoadCurve {
        var curve = LoadCurve.standard
        if let id, let exercise = exercises.first(where: { $0.id == id }) {
            curve = loadCurves.curve(forLift: exercise.kind == .mainLift ? exercise.id : exercise.baseExerciseId)
        }
        if !knowsSetFatigue { curve.fatigue = 0 }
        return curve
    }

    /// When the set was logged: the day's `startedAt` (or `logTimeBase`) plus `t`.
    public static func loggedAt(_ set: Row, day: Day) -> Date? {
        guard let base = day.startedAt ?? day.logTimeBase, let offset = set.double("t") else { return nil }
        return base.addingTimeInterval(offset)
    }

    /// The exercise whose sets a slot logged: the substitute when there is one.
    public static func performedExerciseId(_ slot: Slot) -> UUID? {
        slot.loggedExerciseId ?? slot.exerciseId
    }

    public static func isRide(_ day: Day) -> Bool {
        day.type == InterchangeExport.Day.cyclingSessionType
    }
}

// MARK: - Dates

/// Date parsing and formatting for tool arguments and results.
nonisolated public enum ExchangeDates {
    /// ISO 8601 as the export writes it, or a plain `yyyy-MM-dd` (start of that day, local time).
    public static func parse(_ string: String) -> Date? {
        if let day = parseDay(string) { return day }
        for separator in [Date.ISO8601FormatStyle.TimeZoneSeparator.colon, .omitted] {
            for fractional in [true, false] {
                let style = Date.ISO8601FormatStyle(
                    timeZoneSeparator: separator, includingFractionalSeconds: fractional
                )
                if let date = try? style.parse(string) { return date }
            }
        }
        return nil
    }

    /// `yyyy-MM-dd` → the start of that day in `calendar`'s time zone.
    public static func parseDay(_ string: String, calendar: Calendar = .current) -> Date? {
        let parts = string.split(separator: "-")
        guard string.count == 10, parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]),
              let day = Int(parts[2]),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        // `date(from:)` rolls 2026-02-30 over into March; such a date is no date.
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return date
    }

    /// `yyyy-MM-dd` in `calendar`'s time zone.
    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// ISO 8601 with the local offset, like the export files.
    public static func timestamp(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: .current))
    }
}

// MARK: - Weekly rows of both files (issue #649)

extension ExchangeData {
    static func mergedSeries(
        context: InterchangeWeeklySeries?, history: InterchangeWeeklySeries?
    ) -> InterchangeWeeklySeries? {
        guard let context else { return history }
        guard let history, history.columns == context.columns, history.rulesVersion == context.rulesVersion
        else { return context }
        var merged = context
        let liftKeys = ["weekStart", "cycleId"]
        for id in Set(context.lifts.keys).union(history.lifts.keys) {
            merged.lifts[id] = mergedRows(
                recent: context.lifts[id] ?? [], older: history.lifts[id] ?? [],
                columns: context.columns.lifts, key: liftKeys, date: "weekStart"
            )
        }
        merged.rides = mergedRows(
            recent: context.rides, older: history.rides, columns: context.columns.rides, key: liftKeys,
            date: "weekStart"
        )
        return merged
    }

    static func mergedLoad(
        context: InterchangeTrainingLoad?, history: InterchangeTrainingLoad?
    ) -> InterchangeTrainingLoad? {
        guard var merged = context else { return nil }
        guard let history, history.columns == merged.columns else { return merged }
        merged.weeks = mergedRows(
            recent: merged.weeks ?? [], older: history.weeks ?? [], columns: merged.columns.weeks,
            key: ["week"], date: "week"
        )
        merged.blocks = mergedRows(
            recent: merged.blocks ?? [], older: history.blocks ?? [], columns: merged.columns.blocks,
            key: ["blockId"], date: "start"
        )
        return merged
    }

    /// `recent` plus the rows of `older` whose key `recent` doesn't hold, oldest first by `date`.
    static func mergedRows(
        recent: [[Cell]], older: [[Cell]], columns: [String], key: [String], date: String
    ) -> [[Cell]] {
        func keyOf(_ cells: [Cell]) -> [Cell] {
            let row = Row(cells: cells, columns: columns)
            return key.map { row.cell($0) ?? .null }
        }
        let known = Set(recent.map { keyOf($0).map(String.init(describing:)).joined(separator: "|") })
        let added = older.filter { !known.contains(keyOf($0).map(String.init(describing:)).joined(separator: "|")) }
        guard !added.isEmpty else { return recent }
        return (added + recent).sorted { lhs, rhs in
            let left = Row(cells: lhs, columns: columns).date(date) ?? .distantPast
            let right = Row(cells: rhs, columns: columns).date(date) ?? .distantPast
            return left < right
        }
    }
}
