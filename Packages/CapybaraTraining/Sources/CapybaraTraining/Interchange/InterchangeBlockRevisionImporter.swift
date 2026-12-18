import Foundation
import SwiftData

/// Applies a validated revision of a running block to the store (issue #762). All or nothing:
/// right before writing, the revision is validated again against the store as it is now — a day
/// trained, moved or edited between the preview and "Apply", or a session started on one of its
/// days, rejects it, and nothing is written. Only the days the revision names change; every other
/// day, above all every trained one with its logged sets, stays exactly as it is. The block's
/// frozen 1RMs never change.
@MainActor
public enum InterchangeBlockRevisionImporter {

    nonisolated public enum ImportError: LocalizedError, Equatable {
        /// The data changed since the preview; the revision was not applied.
        case noLongerValid([InterchangePlanIssue])
        case profileMissing
        case saveFailed(String)

        public var errorDescription: String? {
            switch self {
            case .noLongerValid(let issues):
                let message = "The revision no longer fits the data on this iPhone and wasn't applied."
                guard let first = issues.first?.line else { return message }
                return "\(message) \(first)"
            case .profileMissing:
                return "The athlete profile is no longer available."
            case .saveFailed(let detail):
                return "The block couldn't be saved: \(detail)"
            }
        }
    }

    /// What `apply` did beyond the store.
    nonisolated public struct Applied: Equatable, Sendable {
        public var blockID: UUID
        /// Calendar events of the days the revision removed, for the app to delete.
        public var removedCalendarEvents: [String]
    }

    /// The inputs the validator needs for `profile`, from `context` — the preview's and the recheck's.
    public static func inputs(
        for profile: AthleteProfile, context: ModelContext
    ) throws -> (state: InterchangeWeekPlanState, library: InterchangePlanLibrary) {
        let blocks = try context.fetch(FetchDescriptor<TrainingBlock>())
        let exercises = try context.fetch(FetchDescriptor<Exercise>())
        let library = InterchangePlanLibrary.make(
            profile: profile,
            exercises: exercises,
            categories: try context.fetch(FetchDescriptor<ExerciseCategory>()),
            blocks: blocks,
            snapshots: try context.fetch(FetchDescriptor<StrengthSnapshot>())
        )
        let state = InterchangeWeekPlanImporter.state(
            blocks: blocks, profileID: profile.id, athlete: InterchangeAthlete(profile), exercises: exercises,
            withContent: true
        )
        return (state, library)
    }

    /// Re-validates `validated.plan` against the store's current data and, when it still holds,
    /// writes it in one save in a context of its own (a failure leaves nothing half-applied and
    /// never rolls back the main context). `runningDayIDs` are the days of the stopwatch and the
    /// ride slot. After the save the main context reads the changed models again (issue #692).
    @discardableResult
    public static func apply(
        _ validated: InterchangeValidatedBlockRevision, profileID: UUID, runningDayIDs: Set<UUID> = [],
        container: ModelContainer, now: Date = Date(), calendar: Calendar = .current
    ) throws -> Applied {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        guard let profile = try context.fetch(FetchDescriptor<AthleteProfile>()).first(where: { $0.id == profileID })
        else { throw ImportError.profileMissing }
        let fresh = try recheck(
            validated, profile: profile, runningDayIDs: runningDayIDs, context: context, now: now, calendar: calendar
        )
        // Issue #855: the weeks that go and the block's end are what the preview showed.
        guard fresh.removedWeekIndices == validated.removedWeekIndices, fresh.lastDay == validated.lastDay else {
            throw ImportError.noLongerValid([])
        }
        guard let block = try context.fetch(FetchDescriptor<TrainingBlock>())
            .first(where: { $0.id == fresh.blockId && $0.profile?.id == profileID })
        else { throw ImportError.noLongerValid([]) }

        let exercises = try context.fetch(FetchDescriptor<Exercise>()).filter { $0.profile?.id == profileID }
        var resolver = InterchangePlanImporter.Resolver(
            existing: Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        )
        try requireExisting(fresh, resolver: resolver)
        // Every target resolves before anything is written.
        let days = Dictionary(block.allDays.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for operation in fresh.operations {
            if let id = operation.dayId, days[id] == nil { throw ImportError.noLongerValid([]) }
        }

        try writeLibrary(
            fresh, previewed: validated.factorChanges, profile: profile, exercises: exercises,
            resolver: &resolver, context: context
        )
        let cycles = block.sortedCycles + appendWeeks(fresh, to: block, context: context)
        let removedEvents = try writeDays(
            fresh, cycles: cycles, days: days, resolver: resolver, context: context, calendar: calendar
        )
        try removeWeeks(fresh, cycles: cycles, from: block, context: context)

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
        return Applied(blockID: block.id, removedCalendarEvents: removedEvents)
    }

    /// The revision validated again against the store as it is now.
    private static func recheck( // swiftlint:disable:this function_parameter_count
        _ validated: InterchangeValidatedBlockRevision, profile: AthleteProfile, runningDayIDs: Set<UUID>,
        context: ModelContext, now: Date, calendar: Calendar
    ) throws -> InterchangeValidatedBlockRevision {
        let current = try inputs(for: profile, context: context)
        let recheck = InterchangeBlockRevisionValidator.validate(
            validated.plan, state: current.state, library: current.library, runningDayIDs: runningDayIDs,
            now: now, calendar: calendar
        )
        switch recheck {
        case .valid(let fresh): return fresh
        case .invalid(let errors, _): throw ImportError.noLongerValid(errors)
        }
    }

    /// Exercise changes, new exercises and ride templates, before the days that use them. The
    /// exercise changes are the ones the preview showed (`previewed`, old and new values), so a
    /// value edited in the app since then fails the check instead of being overwritten (issue #862).
    private static func writeLibrary( // swiftlint:disable:this function_parameter_count
        _ fresh: InterchangeValidatedBlockRevision, previewed: [InterchangeFactorChange], profile: AthleteProfile,
        exercises: [Exercise], resolver: inout InterchangePlanImporter.Resolver, context: ModelContext
    ) throws {
        do {
            try InterchangeExerciseAdjustments.apply(previewed, to: resolver.existing)
        } catch InterchangeExerciseAdjustments.AdjustmentError.changedSincePreview(let name) {
            throw ImportError.noLongerValid([.error(
                .adjustmentNotVariation, path: name, "This exercise changed since the preview."
            )])
        }
        let categories = try context.fetch(FetchDescriptor<ExerciseCategory>())
            .filter { $0.profile?.id == profile.id }
            .sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
        for (offset, definition) in InterchangePlanValidator.creationOrder(fresh.plan.newExercises ?? []).enumerated() {
            let exercise = InterchangePlanImporter.makeExercise(definition, resolver: resolver, categories: categories)
            exercise.sortOrder = exercises.count + offset
            exercise.profile = profile
            context.insert(exercise)
            resolver.created[definition.key] = exercise
        }
        for template in fresh.plan.rideTemplates ?? [] {
            var own = template
            own.id = template.id.trimmingCharacters(in: .whitespacesAndNewlines)
            profile.saveCustomRideTemplate(own)
        }
    }

    /// Every operation on its day; returns the calendar events of the removed days.
    private static func writeDays( // swiftlint:disable:this function_parameter_count
        _ fresh: InterchangeValidatedBlockRevision, cycles: [TrainingCycle], days: [UUID: TrainingDay],
        resolver: InterchangePlanImporter.Resolver, context: ModelContext, calendar: Calendar
    ) throws -> [String] {
        var touched: Set<UUID> = []
        var removedEvents: [String] = []
        for operation in fresh.operations {
            let cycle = cycles[operation.weekIndex]
            touched.insert(cycle.id)
            switch operation.kind {
            case .remove:
                guard let id = operation.dayId, let day = days[id] else { continue }
                if let event = day.calendarEventIdentifier { removedEvents.append(event) }
                remove(day, context: context)
            case .change:
                guard let id = operation.dayId, let day = days[id] else { continue }
                if let old = day.cycle, old.id != cycle.id { touched.insert(old.id) }
                try change(day, operation, cycle: cycle, resolver: resolver, context: context, calendar: calendar)
            case .add:
                let day = TrainingDay()
                day.date = calendar.startOfDay(for: operation.newDate)
                day.note = operation.newNote ?? ""
                day.plannedStartMinute = operation.newStartMinute
                day.iterationIndex = 0
                day.sortOrder = cycle.days.count
                day.cycle = cycle
                cycle.days.append(day)
                context.insert(day)
                if let content = operation.content {
                    try write(content, to: day, resolver: resolver, context: context)
                }
            }
        }
        for cycle in cycles where touched.contains(cycle.id) { renumber(cycle, calendar: calendar) }
        return removedEvents
    }

    /// Issue #855: the weeks the revision removes, once their days are gone; the weeks after them
    /// move up (`sortOrder` stays contiguous) and a "W<n>" name moves with its week. A week created
    /// from another ("Create weeks") lowers that one's repeats, as "Delete week" does, so it isn't
    /// offered as a week still to create.
    private static func removeWeeks(
        _ fresh: InterchangeValidatedBlockRevision, cycles: [TrainingCycle], from block: TrainingBlock,
        context: ModelContext
    ) throws {
        guard fresh.shortensBlock else { return }
        guard cycles.count == fresh.weekNames.count else { throw ImportError.noLongerValid([]) }
        let names = fresh.finalWeekNames
        for index in fresh.removedWeekIndices {
            let cycle = cycles[index]
            guard cycle.days.isEmpty else { throw ImportError.noLongerValid([]) }
            if let sourceID = cycle.generatedFromCycleId,
               let source = block.cycles.first(where: { $0.id == sourceID }), source.iterations > 1 {
                source.iterations -= 1
            }
            block.cycles.removeAll { $0.id == cycle.id }
            context.delete(cycle)
        }
        for (index, cycle) in cycles.enumerated() {
            if let name = names[index] { cycle.name = name }
        }
        for (index, cycle) in block.sortedCycles.enumerated() { cycle.sortOrder = index }
    }

    // MARK: - Writing

    /// Every library id the revision uses must still exist — checked before anything is inserted.
    private static func requireExisting(
        _ validated: InterchangeValidatedBlockRevision, resolver: InterchangePlanImporter.Resolver
    ) throws {
        var ids = (validated.plan.newExercises ?? []).compactMap(\.oneRepMaxBaseExerciseId)
        for operation in validated.operations {
            if case .exercises(let slots) = operation.content { ids += slots.compactMap(\.exerciseId) }
        }
        ids += (validated.plan.exerciseAdjustments ?? []).map(\.exerciseId)
        if ids.contains(where: { resolver.existing[$0] == nil }) {
            throw ImportError.noLongerValid([])
        }
    }

    /// An existing day into its (new) week, onto its new date, with its new note and content.
    private static func change( // swiftlint:disable:this function_parameter_count
        _ day: TrainingDay, _ operation: InterchangeValidatedBlockRevision.Operation, cycle: TrainingCycle,
        resolver: InterchangePlanImporter.Resolver, context: ModelContext, calendar: Calendar
    ) throws {
        if let old = day.cycle, old.id != cycle.id {
            old.days.removeAll { $0.id == day.id }
            day.cycle = cycle
            cycle.days.append(day)
        }
        if operation.movesDate { WeekPlan.move(day, to: operation.newDate, calendar: calendar) }
        if let note = operation.newNote { day.note = note }
        if operation.changesStart { day.plannedStartMinute = operation.newStartMinute }
        if let content = operation.content {
            try write(content, to: day, resolver: resolver, context: context)
        }
    }

    /// The revision's new weeks as cycles after the block's last one, in order.
    private static func appendWeeks(
        _ validated: InterchangeValidatedBlockRevision, to block: TrainingBlock, context: ModelContext
    ) -> [TrainingCycle] {
        let next = (block.cycles.map(\.sortOrder).max() ?? -1) + 1
        return (validated.plan.newWeeks ?? []).enumerated().map { offset, week in
            let cycle = TrainingCycle()
            cycle.name = validated.newWeekNames.indices.contains(offset)
                ? validated.newWeekNames[offset] : "W\(validated.existingWeekCount + offset + 1)"
            cycle.iterations = 1
            cycle.progressionType = .none
            cycle.sortOrder = next + offset
            cycle.isRoot = false
            cycle.rideScalePercent = week.rideScalePercent == 0 ? nil : week.rideScalePercent
            cycle.isDeload = week.deload == true ? true : nil
            cycle.block = block
            block.cycles.append(cycle)
            context.insert(cycle)
            return cycle
        }
    }

    /// A day's new exercises (the old slots go, with any sets the training screen pre-created) or
    /// its new ride.
    private static func write(
        _ content: InterchangeValidatedBlockRevision.Operation.Content, to day: TrainingDay,
        resolver: InterchangePlanImporter.Resolver, context: ModelContext
    ) throws {
        switch content {
        case .exercises(let slots):
            let old = day.exercises
            day.exercises.removeAll()
            old.forEach { context.delete($0) }
            try InterchangePlanImporter.addSlots(slots, to: day, resolver: resolver, context: context)
        case .ride(let session):
            InterchangeRidePlan.apply(session, to: day)
        }
    }

    /// Out of its relationships first (as `TrainingDayRemoval`), so no array hands out a deleted
    /// model before the save.
    private static func remove(_ day: TrainingDay, context: ModelContext) {
        day.cycle?.days.removeAll { $0.id == day.id }
        let exercises = day.exercises
        day.exercises.removeAll()
        exercises.forEach { context.delete($0) }
        context.delete(day)
    }

    /// The week's days in the app's list order: by date, a strength day before a ride on the same
    /// date, otherwise in their previous order (as the plan import creates them).
    private static func renumber(_ cycle: TrainingCycle, calendar: Calendar) {
        let ordered = cycle.sortedDays.enumerated().sorted { lhs, rhs in
            let left = calendar.startOfDay(for: lhs.element.date)
            let right = calendar.startOfDay(for: rhs.element.date)
            if left != right { return left < right }
            if lhs.element.isCycling != rhs.element.isCycling { return !lhs.element.isCycling }
            return lhs.offset < rhs.offset
        }
        for (index, entry) in ordered.enumerated() { entry.element.sortOrder = index }
    }
}
