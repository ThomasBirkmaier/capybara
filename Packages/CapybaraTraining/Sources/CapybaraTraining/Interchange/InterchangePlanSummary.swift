import Foundation

/// What the import preview (`ClaudePlanImportSheet`, issue #442) shows of a validated plan:
/// period, weeks × days, total sets, every week's days with their exercises or ride (issue #446),
/// the new exercises, the start 1RMs, the warnings and the block note. Pure — names resolve
/// through the library and the plan's own `newExercises`; formatting (units, dates) stays in the view.
nonisolated public struct InterchangePlanSummary: Equatable, Sendable {

    /// Consecutive identical set rows folded into one line ("3 × 5 @ 8").
    nonisolated public struct SetGroup: Equatable, Sendable {
        public var count: Int
        public var set: SetPlan
    }

    nonisolated public struct ExerciseLine: Equatable, Sendable {
        public var name: String
        public var isNew: Bool
        public var target: SetTarget
        public var load: SetLoad
        /// Main lift / variation: the weight derives from the block 1RM.
        public var plansAgainstOneRepMax: Bool
        public var setGroups: [SetGroup]
        public var setCount: Int
        public var note: String
    }

    /// A ride day's plan (issue #446): its name and segments, formatted by the view.
    nonisolated public struct RideLine: Equatable, Sendable {
        public var name: String
        public var segments: [RideSegment]
        public var totalSeconds: Int { segments.totalSeconds }
    }

    nonisolated public struct DayLine: Equatable, Sendable {
        public var date: Date
        public var note: String
        public var exercises: [ExerciseLine]
        /// Set for a ride day, which has no exercises.
        public var ride: RideLine?
        /// Issue #942: the session's start time in minutes after midnight; nil = none.
        public var startMinute: Int?
        public var setCount: Int { exercises.reduce(0) { $0 + $1.setCount } }
    }

    nonisolated public struct WeekLine: Equatable, Sendable {
        public var name: String
        public var days: [DayLine]
    }

    nonisolated public struct NewExerciseLine: Equatable, Sendable {
        public var name: String
        public var kind: ExerciseKind
        public var target: SetTarget
        public var load: SetLoad
        public var categoryName: String?
        public var baseName: String?
        public var factor: Double?
    }

    nonisolated public struct OneRepMaxLine: Equatable, Sendable {
        public var name: String
        public var valueKg: Double
    }

    public var blockName: String
    public var blockNote: String
    public var createdBy: String?
    public var firstDate: Date?
    public var lastDate: Date?
    public var weeks: [WeekLine]
    public var newExercises: [NewExerciseLine]
    public var startOneRepMaxes: [OneRepMaxLine]
    /// Issue #603: the variations whose 1RM factor the plan changes.
    public var factorChanges: [InterchangeFactorChange]
    /// Review M3: the athlete's own ride templates the plan replaces, old against new.
    public var templateReplacements: [InterchangeTemplateReplacement]
    public var warnings: [InterchangePlanIssue]
    /// Issue #720: the block the plan replaces or may update, and what that changes (nil when the
    /// library has no content for it).
    public var replacement: InterchangeBlockReplacement?
    public var replacementDiff: InterchangeBlockDiff?

    public var weekCount: Int { weeks.count }
    public var dayCount: Int { weeks.reduce(0) { $0 + $1.days.count } }
    public var rideCount: Int { weeks.flatMap(\.days).filter { $0.ride != nil }.count }
    public var setCount: Int { weeks.flatMap(\.days).reduce(0) { $0 + $1.setCount } }

    public init(
        _ validated: InterchangeValidatedPlan, library: InterchangePlanLibrary, calendar: Calendar = .current
    ) {
        let plan = validated.plan
        let newByKey = Dictionary(
            (plan.newExercises ?? []).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first }
        )
        func name(exerciseId: UUID?, newExerciseKey: String?) -> String {
            if let exerciseId { return library.exercise(id: exerciseId)?.name ?? exerciseId.uuidString }
            if let newExerciseKey { return newByKey[newExerciseKey]?.name ?? newExerciseKey }
            return ""
        }

        blockName = plan.block.name.trimmingCharacters(in: .whitespacesAndNewlines)
        blockNote = plan.block.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        createdBy = plan.createdBy
        let dates = plan.weeks.flatMap(\.days).map(\.date)
        firstDate = dates.first
        lastDate = dates.last
        weeks = plan.weeks.enumerated().map { index, week in
            WeekLine(
                name: InterchangePlanValidator.weekName(week, index: index),
                days: week.orderedDays(calendar: calendar).map { day in
                    DayLine(
                        date: day.date,
                        note: day.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                        exercises: day.isRide ? [] : (day.exercises ?? []).map { slot in
                            Self.line(slot, library: library, newByKey: newByKey)
                        },
                        ride: day.isRide ? day.cycling.map {
                            Self.rideLine(
                                $0, library: library, planTemplates: plan.rideTemplates ?? [],
                                weekPercent: week.rideScalePercent ?? 0
                            )
                        } : nil,
                        startMinute: day.startTime.flatMap(PlannedStartTime.minute(from:))
                    )
                }
            )
        }
        newExercises = (plan.newExercises ?? []).map { Self.line($0, library: library, name: name) }
        startOneRepMaxes = (plan.block.startOneRepMaxes ?? []).map { entry in
            OneRepMaxLine(
                name: name(exerciseId: entry.exerciseId, newExerciseKey: entry.newExerciseKey),
                valueKg: entry.valueKg
            )
        }
        factorChanges = validated.factorChanges
        templateReplacements = validated.templateReplacements
        warnings = validated.warnings
        replacement = validated.replacement
        replacementDiff = Self.diff(validated, weeks: weeks, library: library, name: name, calendar: calendar)
    }

    /// Issue #720: the plan against the block it replaces. The 1RMs compared are those the import
    /// freezes: the ones valid at the new start, then the plan's on top.
    private static func diff(
        _ validated: InterchangeValidatedPlan, weeks: [WeekLine], library: InterchangePlanLibrary,
        name: (_ exerciseId: UUID?, _ newExerciseKey: String?) -> String, calendar: Calendar
    ) -> InterchangeBlockDiff? {
        guard let replacement = validated.replacement,
              let content = library.existingBlocks.first(where: { $0.id == replacement.blockId })?.content
        else { return nil }
        let plan = validated.plan
        let start = calendar.startOfDay(for: plan.weeks.first?.days.first?.date ?? Date())
        var frozen = library.oneRepMaxes(on: start, calendar: calendar)
        var newLifts: [(name: String, valueKg: Double)] = []
        for entry in plan.block.startOneRepMaxes ?? [] {
            if let id = entry.exerciseId {
                frozen[id] = entry.valueKg
            } else {
                newLifts.append((name: name(nil, entry.newExerciseKey), valueKg: entry.valueKg))
            }
        }
        let names = Dictionary(library.exercises.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return InterchangeBlockDiff(
            old: content, new: weeks, blockNote: plan.block.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            oneRepMaxes: frozen, newLiftOneRepMaxes: newLifts, names: names, calendar: calendar
        )
    }

    private static func line(
        _ definition: InterchangePlan.NewExercise, library: InterchangePlanLibrary,
        name: (_ exerciseId: UUID?, _ newExerciseKey: String?) -> String
    ) -> NewExerciseLine {
        NewExerciseLine(
            name: definition.name,
            kind: definition.kind,
            target: definition.target ?? SetTarget.default(for: definition.kind),
            load: definition.load ?? SetLoad.default(for: definition.kind),
            // An unknown category is only a warning; the exercise is created uncategorized.
            categoryName: definition.categoryName.flatMap { library.hasCategory(named: $0) ? $0 : nil },
            baseName: definition.kind == .variation
                ? name(definition.oneRepMaxBaseExerciseId, definition.oneRepMaxBaseNewExerciseKey)
                : nil,
            factor: definition.kind == .variation ? definition.oneRepMaxFactor : nil
        )
    }

    /// One slot as the preview lists it. Issue #762: also a revision's new exercises.
    static func line(
        _ slot: InterchangePlan.Slot, library: InterchangePlanLibrary,
        newByKey: [String: InterchangePlan.NewExercise]
    ) -> ExerciseLine {
        var name = ""
        var target = SetTarget.reps
        var load = SetLoad.loaded
        var againstOneRepMax = false
        if let id = slot.exerciseId, let info = library.exercise(id: id) {
            (name, target, load) = (info.name, info.target, info.load)
            againstOneRepMax = info.plansAgainstOneRepMax
        } else if let key = slot.newExerciseKey, let definition = newByKey[key] {
            name = definition.name
            target = definition.target ?? SetTarget.default(for: definition.kind)
            load = definition.load ?? SetLoad.default(for: definition.kind)
            againstOneRepMax = definition.kind == .mainLift || definition.kind == .variation
        }
        let plans = slot.sets.map {
            $0.setPlan(target: target, load: load, plansAgainstOneRepMax: againstOneRepMax)
        }
        return ExerciseLine(
            name: name,
            isNew: slot.newExerciseKey != nil,
            target: target,
            load: load,
            plansAgainstOneRepMax: againstOneRepMax,
            setGroups: grouped(plans),
            setCount: plans.count,
            note: slot.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        )
    }

    /// Folds runs of identical rows, keeping their order. Also used by the Today tab (issue #512).
    public static func grouped(_ plans: [SetPlan]) -> [SetGroup] {
        plans.reduce(into: []) { groups, plan in
            if let last = groups.last, last.set == plan {
                groups[groups.count - 1].count += 1
            } else {
                groups.append(SetGroup(count: 1, set: plan))
            }
        }
    }

    /// A ride's preview line. A library day (issue #463) shows its template resolved with the
    /// athlete's current profile, without the day's form.
    static func rideLine(
        _ session: InterchangeCyclingSession, library: InterchangePlanLibrary, planTemplates: [RideTemplate],
        weekPercent: Int = 0
    ) -> RideLine {
        let name = session.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id = session.templateId,
              let template = RideLibrary.template(id: id, custom: planTemplates + library.customRideTemplates)
        else {
            return RideLine(name: name, segments: InterchangeRidePlan.segments(from: session))
        }
        return RideLine(
            name: name.isEmpty ? template.name : name,
            segments: template.resolve(
                profile: library.powerProfile, planPercent: Self.planPercent(session.scalePercent, week: weekPercent)
            ).segments
        )
    }

    /// The day's and the week's percentage together, as the app resolves them.
    static func planPercent(_ day: Int?, week: Int) -> Int {
        let range = InterchangeRidePlan.scalePercentRange
        return min(range.upperBound, max(range.lowerBound, (day ?? 0) + week))
    }
}
