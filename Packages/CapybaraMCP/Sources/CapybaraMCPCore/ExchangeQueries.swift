import CapybaraTraining
import Foundation

/// The read-only questions Claude can ask of the export (issue #524). Every answer is plain JSON
/// with names next to ids; numbers come straight from the file or from the app's own rules
/// (`OneRepMax`), so Claude and the app never disagree.
public struct ExchangeQueries {
    public let data: ExchangeData
    public let calendar: Calendar
    /// "Today" for the default date ranges.
    public let now: Date

    public init(data: ExchangeData, calendar: Calendar = .current, now: Date = Date()) {
        self.data = data
        self.calendar = calendar
        self.now = now
    }

    /// One day with the block and week it belongs to.
    struct PlacedDay {
        let block: ExchangeData.Block
        let cycle: ExchangeData.Cycle
        let day: ExchangeData.Day
    }

    /// Every day of every block, by calendar day and, within a day, in the order the sessions
    /// began (`startTime`, issue #1117): a ride filed after the strength day of its date still
    /// comes first when it was ridden in the morning.
    var placedDays: [PlacedDay] {
        data.blocks.flatMap { block in
            block.cycles.flatMap { cycle in cycle.days.map { PlacedDay(block: block, cycle: cycle, day: $0) } }
        }
        .map { (placed: $0, day: calendar.startOfDay(for: $0.day.date), start: startTime($0.day)) }
        .enumerated()
        .sorted { lhs, rhs in
            let left = lhs.element, right = rhs.element
            if left.day != right.day { return left.day < right.day }
            if left.start != right.start { return left.start < right.start }
            return lhs.offset < rhs.offset
        }
        .map(\.element.placed)
    }

    // MARK: - Exercises

    /// The columns of `list_exercises`' table (issue #649; `muscles` and `systemicLoad` since issue
    /// #862).
    static let exerciseColumns = [
        "id", "name", "kind", "target", "load", "category", "muscles", "systemicLoad", "baseExercise",
        "oneRepMaxFactor", "oneRepMaxKg", "learnedFactor", "proposedFactor"
    ]

    /// Issue #862: an exercise counts for a muscle filter from this share of the group on (a hair
    /// below, so 0.15 of shares that sum to 1 + rounding still counts).
    static let muscleFilterMinimumShare = 0.15

    /// The library as a table (issue #649), filtered by name words, a category, a kind and a muscle
    /// group. Without any filter (and without `all`) only the main lifts and the exercises the last
    /// two started blocks and the planned ones use, with the count of the rest. With a muscle group
    /// the exercises that train it most come first.
    public func exercises(
        matching query: String?, category: String? = nil, kind: String? = nil, muscle: String? = nil,
        all: Bool = false
    ) -> JSONValue {
        let wanted = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let wantedCategory = category?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let wantedKind = kind?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let wantedMuscle = muscle?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let group = MuscleGroup(rawValue: wantedMuscle)
        let filtered = wanted.isEmpty && wantedCategory.isEmpty && wantedKind.isEmpty && wantedMuscle.isEmpty
        let recent = filtered && !all ? recentExerciseIDs() : nil
        let minimumShare = Self.muscleFilterMinimumShare - 1e-9
        let rows = data.exercises
            .filter { wanted.isEmpty || Self.nameMatches($0.name, query: wanted) }
            .filter { wantedCategory.isEmpty || $0.category?.lowercased() == wantedCategory }
            .filter { wantedKind.isEmpty || $0.kindRaw.lowercased() == wantedKind }
            .filter { wantedMuscle.isEmpty || Self.share(of: wantedMuscle, in: $0) >= minimumShare }
            .filter { exercise in recent.map { $0.contains(exercise.id) || exercise.kind == .mainLift } ?? true }
            .sorted { lhs, rhs in
                let left = Self.share(of: wantedMuscle, in: lhs)
                let right = Self.share(of: wantedMuscle, in: rhs)
                if left != right { return left > right }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        let omitted = data.exercises.count - rows.count
        let kinds = ExerciseKind.allCases.map(\.rawValue)
        let unknownKind = !wantedKind.isEmpty && !kinds.contains(wantedKind)
        let muscles = MuscleGroup.allCases.map(\.rawValue).joined(separator: ", ")
        let notes = [
            unknownKind ? "No kind \"\(kind ?? "")\". Kinds: \(kinds.joined(separator: ", "))." : nil,
            !wantedMuscle.isEmpty && group == nil ? "No muscle group \"\(muscle ?? "")\". Groups: \(muscles)." : nil
        ].compactMap { $0 }
        return .compact([
            "note": notes.isEmpty ? .null : .string(notes.joined(separator: " ")),
            "count": .integer(rows.count),
            "exercises": Self.table(columns: Self.exerciseColumns, rows: rows.map(exerciseRow)),
            "omitted": recent != nil && omitted > 0 ? .integer(omitted) : .null,
            "more": recent != nil && omitted > 0
                ? """
                    Only the main lifts and the exercises of the recent and planned blocks. Search with \
                    "query", "category", "kind" or "muscle", or pass "all": true for the whole library.
                    """
                : .null
        ])
    }

    /// Issue #862: a name matches when it contains the query, or every word of the query starts a
    /// word of the name, in any order ("raise lateral" finds "Lateral Raise").
    static func nameMatches(_ name: String, query: String) -> Bool {
        if name.localizedCaseInsensitiveContains(query) { return true }
        let queryWords = ExerciseSimilarity.words(query)
        guard !queryWords.isEmpty else { return false }
        let nameWords = ExerciseSimilarity.words(name)
        return queryWords.allSatisfy { word in nameWords.contains { $0.hasPrefix(word) } }
    }

    /// The exercise's share of `slug` among its known, positive groups — the split `muscleText`
    /// shows (0 without shares or when `slug` is empty).
    static func share(of slug: String, in exercise: ExchangeData.Exercise) -> Double {
        guard let group = MuscleGroup(rawValue: slug) else { return 0 }
        let shares = knownShares(exercise.muscleShares)
        let total = shares.values.reduce(0, +)
        guard total > 0, let share = shares[group] else { return 0 }
        return share / total
    }

    /// The shares of the muscle groups this build knows, positive ones only.
    static func knownShares(_ shares: [String: Double]) -> [MuscleGroup: Double] {
        shares.reduce(into: [MuscleGroup: Double]()) { result, pair in
            if let group = MuscleGroup(rawValue: pair.key), pair.value > 0 { result[group, default: 0] += pair.value }
        }
    }

    /// Issue #862: the muscle shares as whole percents, heaviest first, e.g.
    /// "quads 40, glutes 30, lower_back_erectors 15, core 15"; nil without shares.
    static func muscleText(_ shares: [String: Double]) -> String? {
        let rows = MuscleShareNormalizer.rows(from: knownShares(shares))
        guard !rows.isEmpty else { return nil }
        return rows.map { "\($0.group.rawValue) \($0.percent)" }.joined(separator: ", ")
    }

    /// The exercises (and their variations' base lifts) that the last two started blocks and every
    /// planned block use.
    func recentExerciseIDs() -> Set<UUID> {
        let started = data.trainingBlocks.filter { $0.status != .planning }.suffix(2)
        let planned = data.trainingBlocks.filter { $0.status == .planning }
        var ids = Set<UUID>()
        for block in started + planned {
            for slot in block.cycles.flatMap(\.days).flatMap({ $0.exercises ?? [] }) {
                for id in [slot.exerciseId, slot.loggedExerciseId].compactMap({ $0 }) {
                    ids.insert(id)
                    if let base = data.exercise(id: id)?.baseExerciseId { ids.insert(base) }
                }
            }
        }
        return ids
    }

    private func exerciseRow(_ exercise: ExchangeData.Exercise) -> [JSONValue] {
        [
            .string(exercise.id.uuidString),
            .string(exercise.name),
            .string(exercise.kindRaw),
            .string(exercise.targetRaw),
            .string(exercise.loadRaw),
            .text(exercise.category),
            .text(Self.muscleText(exercise.muscleShares)),
            .decimal(exercise.systemicLoad),
            .text(data.exerciseName(exercise.baseExerciseId)),
            .decimal(exercise.oneRepMaxFactor),
            .decimal(data.oneRepMaxes[exercise.id]?.kg),
            // Issue #735: what a variation's own sets say about its factor, and the app's proposal.
            .decimal(data.learnedFactors[exercise.id].map { ($0.factor * 100).rounded() / 100 }),
            .decimal(data.learnedFactors[exercise.id]?.proposed)
        ]
    }

    func exerciseSummary(_ exercise: ExchangeData.Exercise) -> JSONValue {
        let oneRepMax = data.oneRepMaxes[exercise.id]
        return .compact([
            "id": .string(exercise.id.uuidString),
            "name": .string(exercise.name),
            "kind": .string(exercise.kindRaw),
            "target": .string(exercise.targetRaw),
            "load": .string(exercise.loadRaw),
            "category": .text(exercise.category),
            "muscles": .text(Self.muscleText(exercise.muscleShares)),
            "systemicLoad": .decimal(exercise.systemicLoad),
            "baseExercise": .text(data.exerciseName(exercise.baseExerciseId)),
            "oneRepMaxFactor": .decimal(exercise.oneRepMaxFactor),
            "oneRepMaxKg": .decimal(oneRepMax?.kg),
            "oneRepMaxSource": .text(oneRepMax?.source),
            "oneRepMaxSince": .text(oneRepMax?.since.map { ExchangeDates.day($0, calendar: calendar) })
        ])
    }

    /// The exercise an argument names: an id, an exact name, or the one name containing it.
    public func resolveExercise(_ argument: String) throws(ExchangeError) -> ExchangeData.Exercise {
        let trimmed = argument.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = UUID(uuidString: trimmed) {
            guard let exercise = data.exercise(id: id) else {
                throw ExchangeError("No exercise with id \(trimmed) in the library.")
            }
            return exercise
        }
        let wanted = trimmed.lowercased()
        if let exact = data.exercises.first(where: { $0.name.lowercased() == wanted }) { return exact }
        let candidates = data.exercises.filter { $0.name.lowercased().contains(wanted) }
        guard candidates.count == 1, let only = candidates.first else {
            let names = candidates.map(\.name).sorted().joined(separator: ", ")
            throw ExchangeError(candidates.isEmpty
                ? "No exercise named like \"\(trimmed)\". Use list_exercises to find the name or id."
                : "\"\(trimmed)\" matches several exercises: \(names). Name one exactly or pass its id.")
        }
        return only
    }

    // MARK: - Date range

    /// `from`/`to` as `yyyy-MM-dd` (inclusive); `to` defaults to today, `from` to `defaultDays`
    /// before `to`.
    public func range(from: String?, to: String?, defaultDays: Int) throws(ExchangeError) -> ClosedRange<Date> {
        let today = calendar.startOfDay(for: now)
        let end = try day(to, name: "to") ?? today
        let start = try day(from, name: "from")
            ?? calendar.date(byAdding: .day, value: -defaultDays, to: end) ?? end
        guard start <= end else { throw ExchangeError("\"from\" is after \"to\".") }
        let endOfDay = calendar.date(byAdding: DateComponents(day: 1, second: -1), to: end) ?? end
        return start...endOfDay
    }

    private func day(_ value: String?, name: String) throws(ExchangeError) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        guard let date = ExchangeDates.parseDay(value, calendar: calendar) else {
            throw ExchangeError("\"\(name)\" must be a date like 2026-11-24.")
        }
        return date
    }

    // MARK: - Shared formatting

    func dayLabel(_ date: Date) -> JSONValue {
        .string(ExchangeDates.day(date, calendar: calendar))
    }

    func plannedSetValues(_ set: ExchangeData.Row) -> JSONValue {
        .compact([
            "reps": .integer(set.int("reps")),
            "rpe": .decimal(set.double("rpe")),
            "weightKg": .decimal(set.double("weightKg")),
            "durationSeconds": .decimal(set.double("durationSeconds")),
            "amrap": set.flag("amrap") ? .bool(true) : .null
        ])
    }

    /// `exerciseId`: the exercise the set was logged for, whose load curve reads its e1RM;
    /// `priorSets`: the sets of it before this one that day (issue #1091), for `measuredKg`.
    func loggedSetValues(_ set: ExchangeData.Row, exerciseId: UUID?, priorSets: Int = 0) -> JSONValue {
        let fresh = data.reliableEstimate(set, exerciseId: exerciseId)
        let measured = priorSets > 0 ? data.reliableEstimate(set, exerciseId: exerciseId, priorSets: priorSets) : nil
        return .compact([
            "set": .integer(set.int("setIndex").map { $0 + 1 }),
            "reps": .integer(set.int("reps")),
            "weightKg": .decimal(set.double("weightKg")),
            "rpe": .decimal(set.double("rpe")),
            "durationSeconds": .decimal(set.double("durationSeconds")),
            "skipped": set.flag("skipped") ? .bool(true) : .null,
            "e1rmKg": .decimal(fresh.map { ($0 * 10).rounded() / 10 }),
            "setsBefore": priorSets > 0 ? .integer(priorSets) : .null,
            "measuredKg": measured.flatMap { value in fresh == value ? nil : value }
                .map { .decimal(($0 * 10).rounded() / 10) } ?? .null
        ])
    }

    /// Issue #649: a table — the column names once, then one array per row — instead of one object
    /// per row with every name spelled out again.
    static func table(columns: [String], rows: [[JSONValue]]) -> JSONValue {
        .object(["columns": .array(columns.map(JSONValue.string)), "rows": .array(rows.map(JSONValue.array))])
    }

    /// Where the answer's data came from, so Claude can say how fresh it is.
    var source: JSONValue {
        .compact([
            "contextExportedAt": .string(ExchangeDates.timestamp(data.context.exportedAt)),
            "historyExportedAt": .text(data.history.map { ExchangeDates.timestamp($0.exportedAt) }),
            "historyLagsBehind": data.historyLagsBehind ? .bool(true) : .null
        ])
    }
}
