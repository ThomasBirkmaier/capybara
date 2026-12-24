import Foundation
import SwiftData

/// Creates a validated `capybara.plan` (issue #442) in the store: first the new library exercises,
/// then the block — modeled on `BlockPlanner.createBlock`/`insertCycle` — with one cycle per week
/// (a single iteration, no progression; the first week is the root), its dated days and every
/// slot's set rows — or, for a ride day (issue #446), its segments.
///
/// All or nothing: everything is built in a dedicated `ModelContext` of the container and saved
/// once at the end (`saveChangesOrThrow`). Any failure — an exercise that vanished since
/// validation, a failing fetch or save — simply abandons that context, so neither a half block nor
/// an orphaned exercise remains, and the app's main context (with whatever else is pending there)
/// is never rolled back. The save reaches the main context's `@Query`s like any other save to the
/// container. Logged training data is never touched.
/// The imported block is an ordinary block in Planning; it keeps no link to the file.
/// Issue #720: `replaceBlock` writes a plan into a block that hasn't begun instead.
@MainActor
public enum InterchangePlanImporter {

    nonisolated public enum ImportError: LocalizedError, Equatable {
        /// An exercise the plan references is no longer in the library.
        case exerciseMissing(UUID)
        /// The athlete profile is no longer in the store.
        case profileMissing
        /// Issue #603: an adjusted exercise is no longer a variation with a base, or its factor
        /// changed since the preview.
        case adjustmentNoLongerFits(String)
        /// Issue #720: the block to replace is gone.
        case blockMissing
        /// Issue #720: the block began since the preview (or one of its sessions is running).
        case blockStarted(String)
        case saveFailed(String)

        public var errorDescription: String? {
            switch self {
            case .exerciseMissing(let id):
                "The exercise \(id.uuidString) is no longer in the library."
            case .profileMissing:
                "The athlete profile is no longer available."
            case .adjustmentNoLongerFits(let name):
                "\(name) changed since the preview, so the plan wasn't imported. Open it again."
            case .blockMissing:
                "The block to update is no longer there."
            case .blockStarted(let name):
                "\(name) has begun since the preview, so it wasn't updated. Nothing was changed."
            case .saveFailed(let detail):
                "The block couldn't be saved: \(detail)"
            }
        }
    }

    /// Imports `validated` for the profile `profileID` into `container`. Returns the new block's id
    /// (in Planning) — re-fetch it by id in whichever context needs the model.
    @discardableResult
    public static func importPlan(
        _ validated: InterchangeValidatedPlan,
        profileID: UUID,
        container: ModelContainer,
        calendar: Calendar = .current
    ) throws -> UUID {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        guard let profile = try context.fetch(FetchDescriptor<AthleteProfile>()).first(where: { $0.id == profileID })
        else { throw ImportError.profileMissing }
        let block = try build(validated.plan, into: nil, profile: profile, context: context, calendar: calendar)
        try applyFactorChanges(validated.factorChanges, profile: profile, context: context)
        do {
            try context.saveChangesOrThrow()
        } catch {
            throw ImportError.saveFailed(error.localizedDescription)
        }
        // Issue #692: the plan may have changed variations' factors and the profile's ride
        // templates, which the main context holds with their old values.
        container.rereadInMainContext(AthleteProfile.self)
        container.rereadInMainContext(Exercise.self)
        return block.id
    }

    /// What `replaceBlock` did beyond the store.
    nonisolated public struct Replaced: Equatable, Sendable {
        public var blockID: UUID
        /// Calendar events of days the new plan no longer has, for the app to remove.
        public var removedCalendarEvents: [String]
    }

    /// Issue #720, "Update block": replaces the weeks, days, exercises, sets, rides, start 1RMs and
    /// block note of the block `blockID` with the plan's, in one save like `importPlan`. The block
    /// keeps its id, place, creation date and lifecycle state (a draft stays a draft). It must not
    /// have begun — checked again here against the store, and none of its days may hold a
    /// running session (`sessionDayIDs`, the slots' day ids) — or nothing is changed. A new day on
    /// the date (and of the kind) of an old one keeps that day's calendar event.
    @discardableResult
    public static func replaceBlock(
        _ blockID: UUID,
        with validated: InterchangeValidatedPlan,
        profileID: UUID,
        sessionDayIDs: [UUID?] = [],
        container: ModelContainer,
        calendar: Calendar = .current
    ) throws -> Replaced {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        guard let profile = try context.fetch(FetchDescriptor<AthleteProfile>()).first(where: { $0.id == profileID })
        else { throw ImportError.profileMissing }
        guard let block = try context.fetch(FetchDescriptor<TrainingBlock>())
            .first(where: { $0.id == blockID && $0.profile?.id == profileID })
        else { throw ImportError.blockMissing }
        try requireReplaceable(block, sessionDayIDs: sessionDayIDs)
        let oldDays = block.allDays

        var events = oldDays.compactMap { day in
            day.calendarEventIdentifier.map {
                (day: calendar.startOfDay(for: day.date), isRide: day.isCycling, id: $0)
            }
        }
        // Out of their relationships first (as `TrainingDayRemoval`), so no array hands out a
        // deleted model before the save.
        let oldCycles = block.cycles
        block.cycles.removeAll()
        for cycle in oldCycles {
            let days = cycle.days
            cycle.days.removeAll()
            for day in days {
                let exercises = day.exercises
                day.exercises.removeAll()
                exercises.forEach { context.delete($0) }
                context.delete(day)
            }
            context.delete(cycle)
        }

        try build(validated.plan, into: block, profile: profile, context: context, calendar: calendar)
        for day in block.allDays {
            let key = calendar.startOfDay(for: day.date)
            guard let index = events.firstIndex(where: { $0.day == key && $0.isRide == day.isCycling })
            else { continue }
            day.calendarEventIdentifier = events.remove(at: index).id
        }
        try applyFactorChanges(validated.factorChanges, profile: profile, context: context)
        do {
            try context.saveChangesOrThrow()
        } catch {
            throw ImportError.saveFailed(error.localizedDescription)
        }
        container.rereadInMainContext(AthleteProfile.self)
        container.rereadInMainContext(Exercise.self)
        container.rereadInMainContext(TrainingBlock.self)
        container.rereadInMainContext(TrainingCycle.self)
        container.rereadInMainContext(TrainingDay.self)
        container.rereadInMainContext(PlannedExercise.self)
        return Replaced(blockID: block.id, removedCalendarEvents: events.map { $0.id })
    }

    /// Issue #720: throws `blockStarted` unless a plan may replace `block` now: it hasn't begun
    /// (`planReplaceability`) and none of its days holds a running session (`sessionDayIDs`).
    public static func requireReplaceable(_ block: TrainingBlock, sessionDayIDs: [UUID?]) throws {
        let running = Set(sessionDayIDs.compactMap { $0 })
        guard block.planReplaceability == .replaceable, !block.allDays.contains(where: { running.contains($0.id) })
        else { throw ImportError.blockStarted(block.name) }
    }

    // MARK: - Building

    /// Builds the plan into a new block, or (issue #720) into `target`, emptied by the caller.
    @discardableResult
    private static func build(
        _ plan: InterchangePlan, into target: TrainingBlock?, profile: AthleteProfile, context: ModelContext,
        calendar: Calendar
    ) throws -> TrainingBlock {
        let exercises = try context.fetch(FetchDescriptor<Exercise>()).filter { $0.profile?.id == profile.id }
        let categories = try context.fetch(FetchDescriptor<ExerciseCategory>())
            .filter { $0.profile?.id == profile.id }
            .sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
        let snapshots = try context.fetch(FetchDescriptor<StrengthSnapshot>())
            .filter { $0.profile?.id == profile.id }
        let blocks = try context.fetch(FetchDescriptor<TrainingBlock>())
            .filter { $0.profile?.id == profile.id }

        let byID = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var resolver = Resolver(existing: byID)
        try resolver.requireExisting(in: plan)

        let ordered = InterchangePlanValidator.creationOrder(plan.newExercises ?? [])
        for (offset, definition) in ordered.enumerated() {
            let exercise = makeExercise(definition, resolver: resolver, categories: categories)
            exercise.sortOrder = exercises.count + offset
            exercise.profile = profile
            context.insert(exercise)
            resolver.created[definition.key] = exercise
        }

        // Issue #463: the plan's new ride templates join the athlete's own library first, so the
        // days below find them by id.
        for template in plan.rideTemplates ?? [] {
            var own = template
            own.id = template.id.trimmingCharacters(in: .whitespacesAndNewlines)
            profile.saveCustomRideTemplate(own)
        }

        let block = target ?? newBlock(profile: profile, after: blocks, context: context)
        fill(block, from: plan, snapshots: snapshots, resolver: resolver, calendar: calendar)

        for (weekIndex, week) in plan.weeks.enumerated() {
            let cycle = makeCycle(week, index: weekIndex, block: block, context: context)
            for (dayIndex, planDay) in week.orderedDays(calendar: calendar).enumerated() {
                let isFirstDay = weekIndex == 0 && dayIndex == 0
                let day = TrainingDay()
                day.date = calendar.startOfDay(for: planDay.date)
                day.plannedStartMinute = planDay.startTime.flatMap(PlannedStartTime.minute(from:))
                day.note = dayNote(planDay.note, blockNote: isFirstDay ? plan.block.note : nil)
                day.sortOrder = dayIndex
                day.iterationIndex = 0
                day.cycle = cycle
                cycle.days.append(day)
                context.insert(day)
                if planDay.isRide, let session = planDay.cycling {
                    InterchangeRidePlan.apply(session, to: day)
                } else {
                    try addSlots(planDay.exercises ?? [], to: day, resolver: resolver, context: context)
                }
            }
        }
        return block
    }

    /// Issue #603: the adjusted variations' new factors, in the import's context so they are saved
    /// together with the block — or, when one changed since the preview, nothing is.
    private static func applyFactorChanges(
        _ changes: [InterchangeFactorChange], profile: AthleteProfile, context: ModelContext
    ) throws {
        guard !changes.isEmpty else { return }
        let exercises = try context.fetch(FetchDescriptor<Exercise>()).filter { $0.profile?.id == profile.id }
        do {
            try InterchangeExerciseAdjustments.apply(
                changes, to: Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            )
        } catch InterchangeExerciseAdjustments.AdjustmentError.changedSincePreview(let name) {
            throw ImportError.adjustmentNoLongerFits(name)
        }
    }

    /// One week of the plan as a cycle of `block`, without its days.
    private static func makeCycle(
        _ week: InterchangePlan.Week, index weekIndex: Int, block: TrainingBlock, context: ModelContext
    ) -> TrainingCycle {
        let cycle = TrainingCycle()
        cycle.name = InterchangePlanValidator.weekName(week, index: weekIndex)
        cycle.iterations = 1
        cycle.progressionType = .none
        cycle.sortOrder = weekIndex
        cycle.isRoot = weekIndex == 0
        cycle.isDeload = week.deload
        cycle.block = block
        block.cycles.append(cycle)
        context.insert(cycle)
        return cycle
    }

    /// An empty block of `profile`, sorted after its `blocks`.
    private static func newBlock(
        profile: AthleteProfile, after blocks: [TrainingBlock], context: ModelContext
    ) -> TrainingBlock {
        let block = TrainingBlock()
        block.profile = profile
        block.sortOrder = blocks.map(\.sortOrder).max().map { $0 + 1 } ?? 0
        context.insert(block)
        return block
    }

    /// The block's own fields from the plan: name, start, weekdays and frozen 1RMs. Lifecycle,
    /// place and owner are the caller's (a new block, or the one a plan replaces, issue #720).
    private static func fill(
        _ block: TrainingBlock, from plan: InterchangePlan, snapshots: [StrengthSnapshot],
        resolver: Resolver, calendar: Calendar
    ) {
        block.name = plan.block.name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Issue #574: a Claude plan is spelled out to the end, so it arrives scheduled
        // (`isPlanningFinished` keeps its default `true`): waiting for its first day, running from then on.
        let firstDate = plan.weeks.first?.days.first?.date ?? Date()
        block.startDate = calendar.startOfDay(for: firstDate)
        block.defaultTrainingWeekdays = plan.block.trainingWeekdays
        // Frozen 1RMs as in `BlockPlanner.createBlock`, then the plan's start values on top.
        var oneRepMaxes = PhysiologyResolver.snapshot(for: block.startDate, in: snapshots)?.oneRepMaxes ?? [:]
        for entry in plan.block.startOneRepMaxes ?? [] {
            guard let id = resolver.exerciseID(exerciseId: entry.exerciseId, newExerciseKey: entry.newExerciseKey)
            else { continue }
            oneRepMaxes[id] = entry.valueKg
        }
        block.plannedOneRepMaxes = oneRepMaxes
    }

    /// The day's note; the block note (rationale and goal) goes first on the block's first day.
    static func dayNote(_ note: String?, blockNote: String?) -> String {
        let parts = [blockNote, note]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.joined(separator: "\n\n")
    }

    /// The slots of a plan day on `day`, in order. Issue #762: also a revision's new exercise list.
    static func addSlots(
        _ slots: [InterchangePlan.Slot], to day: TrainingDay, resolver: Resolver, context: ModelContext
    ) throws {
        for (index, slot) in slots.enumerated() {
            guard let exercise = resolver.exercise(exerciseId: slot.exerciseId, newExerciseKey: slot.newExerciseKey)
            else { throw ImportError.exerciseMissing(slot.exerciseId ?? UUID()) }
            let plans = slot.sets.map { setPlan($0, for: exercise) }
            let planned = PlannedExercise()
            planned.exercise = exercise
            planned.sortOrder = index
            planned.note = slot.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            // Base = the first row with an RPE (a lighter row without one, issue #1117, isn't the
            // set a row added in the gym copies), overrides = every row (Claude spells out each set).
            planned.plannedSets = plans.count
            if let first = plans.first(where: { $0.rpe > 0 }) ?? plans.first {
                planned.plannedReps = first.reps
                planned.targetRPE = first.rpe
                planned.plannedWeightManual = first.weight
                planned.plannedDurationManual = first.durationSeconds
            }
            planned.setPlanOverrides = plans
            planned.day = day
            day.exercises.append(planned)
            context.insert(planned)
        }
    }

    static func setPlan(_ set: InterchangePlan.PlannedSet, for exercise: Exercise) -> SetPlan {
        set.setPlan(
            target: exercise.target, load: exercise.load,
            plansAgainstOneRepMax: OneRepMax.treatAsMainLift(exercise)
        )
    }

    // MARK: - New exercises

    /// A custom exercise exactly as the exercise editor saves one: nil-when-default axes, base +
    /// factor only for a variation, the plan's systemic load for a lifting kind (issue #862; absent
    /// = inherited, nil), normalized muscle shares.
    static func makeExercise(
        _ definition: InterchangePlan.NewExercise, resolver: Resolver, categories: [ExerciseCategory]
    ) -> Exercise {
        let exercise = Exercise()
        exercise.name = definition.name.trimmingCharacters(in: .whitespacesAndNewlines)
        exercise.kind = definition.kind
        let target = definition.target ?? SetTarget.default(for: definition.kind)
        let load = definition.load ?? SetLoad.default(for: definition.kind)
        exercise.measurementTargetRaw = target == SetTarget.default(for: definition.kind) ? nil : target.rawValue
        exercise.loadModeRaw = load == SetLoad.default(for: definition.kind) ? nil : load.rawValue
        if definition.kind == .variation {
            exercise.oneRMBaseExerciseId = resolver.exerciseID(
                exerciseId: definition.oneRepMaxBaseExerciseId, newExerciseKey: definition.oneRepMaxBaseNewExerciseKey
            )
            exercise.oneRMFactor = definition.oneRepMaxFactor
        }
        exercise.strainFactor = Strain.bearsStrain(definition.kind) ? definition.systemicLoad : nil
        exercise.muscleShares = (definition.muscleShares ?? [:]).reduce(into: [:]) { result, pair in
            if let group = MuscleGroup(rawValue: pair.key) { result[group] = pair.value }
        }
        // An unknown name (a validator warning) leaves the exercise uncategorized.
        if let name = definition.categoryName {
            let wanted = InterchangePlanLibrary.normalizedName(name)
            exercise.category = categories.first { InterchangePlanLibrary.normalizedName($0.name) == wanted }
        }
        return exercise
    }

    // MARK: - Reference resolution

    struct Resolver {
        let existing: [UUID: Exercise]
        var created: [String: Exercise] = [:]

        func exercise(exerciseId: UUID?, newExerciseKey: String?) -> Exercise? {
            if let exerciseId { return existing[exerciseId] }
            if let newExerciseKey { return created[newExerciseKey] }
            return nil
        }

        func exerciseID(exerciseId: UUID?, newExerciseKey: String?) -> UUID? {
            if let exerciseId { return existing[exerciseId]?.id }
            if let newExerciseKey { return created[newExerciseKey]?.id }
            return nil
        }

        /// Every library id the plan uses must still exist — checked before anything is inserted.
        func requireExisting(in plan: InterchangePlan) throws {
            var ids = (plan.block.startOneRepMaxes ?? []).compactMap(\.exerciseId)
            ids += (plan.newExercises ?? []).compactMap(\.oneRepMaxBaseExerciseId)
            ids += plan.weeks.flatMap(\.days).flatMap { $0.exercises ?? [] }.compactMap(\.exerciseId)
            ids += (plan.exerciseAdjustments ?? []).map(\.exerciseId)
            if let missing = ids.first(where: { existing[$0] == nil }) {
                throw ImportError.exerciseMissing(missing)
            }
        }
    }
}
