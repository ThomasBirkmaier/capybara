import Foundation
import SwiftData

/// Creates a validated history file (issue #590) in the store: first the new library exercises
/// (as `InterchangePlanImporter` does), then every past block as a **closed** block with one cycle
/// per week, its trained or skipped days, and per exercise the performed sets as `LoggedSet`s.
///
/// Nothing new is stored: statistics, personal bests, the e1RM history, weekly series and the
/// export already derive everything from logged sets of completed days, so the imported training
/// counts like training logged in the app. The 1RMs in Progress stay untouched; each block freezes
/// the 1RMs recorded on or before its start, never a later one, and estimates the rest from its
/// own sets (`InterchangeHistoryOneRepMaxes`).
///
/// - The plan rows of a slot mirror its performed sets (reps, RPE, the kg lifted, also for lifts
///   the app plans against the 1RM), so plan vs. actual reads "as planned" — the old records hold
///   no separate plan.
/// - The records carry no time of day: every set gets its day at noon (clear of time-zone day
///   shifts), one minute apart in file order, so the order within the day is kept.
///
/// All or nothing in a dedicated `ModelContext`, saved once (`saveChangesOrThrow`), like the plan
/// import; any failure abandons that context and leaves the store as it was.
@MainActor
public enum InterchangeHistoryImporter {

    /// Imports `validated` for the profile `profileID` into `container`. Returns the new blocks'
    /// ids in file order — re-fetch them by id in whichever context needs the models.
    @discardableResult
    public static func importHistory(
        _ validated: InterchangeValidatedHistory,
        profileID: UUID,
        container: ModelContainer,
        calendar: Calendar = .current
    ) throws -> [UUID] {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        guard let profile = try context.fetch(FetchDescriptor<AthleteProfile>()).first(where: { $0.id == profileID })
        else { throw InterchangePlanImporter.ImportError.profileMissing }
        let blocks = try build(validated.plan, profile: profile, context: context, calendar: calendar)
        do {
            try context.saveChangesOrThrow()
        } catch {
            throw InterchangePlanImporter.ImportError.saveFailed(error.localizedDescription)
        }
        return blocks.map(\.id)
    }

    // MARK: - Building

    private static func build(
        _ history: InterchangeHistoryPlan, profile: AthleteProfile, context: ModelContext, calendar: Calendar
    ) throws -> [TrainingBlock] {
        let exercises = try context.fetch(FetchDescriptor<Exercise>()).filter { $0.profile?.id == profile.id }
        let categories = try context.fetch(FetchDescriptor<ExerciseCategory>())
            .filter { $0.profile?.id == profile.id }
            .sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
        let snapshots = try context.fetch(FetchDescriptor<StrengthSnapshot>())
            .filter { $0.profile?.id == profile.id }
        let existingBlocks = try context.fetch(FetchDescriptor<TrainingBlock>())
            .filter { $0.profile?.id == profile.id }

        let byID = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var resolver = InterchangePlanImporter.Resolver(existing: byID)
        try requireExisting(in: history, resolver: resolver)

        makeNewExercises(
            history, after: exercises.count, profile: profile, categories: categories, resolver: &resolver
        ).forEach(context.insert)

        var sortOrder = existingBlocks.map(\.sortOrder).max().map { $0 + 1 } ?? 0
        var created: [TrainingBlock] = []
        for past in history.blocks {
            let block = makeBlock(past, profile: profile, calendar: calendar)
            block.sortOrder = sortOrder
            sortOrder += 1
            context.insert(block)
            for (weekIndex, week) in past.weeks.enumerated() {
                let cycle = makeCycle(week, index: weekIndex, block: block, context: context)
                for (dayIndex, entry) in week.days.enumerated() {
                    let day = TrainingDay()
                    day.date = calendar.startOfDay(for: entry.date)
                    day.note = InterchangePlanImporter.dayNote(
                        entry.note, blockNote: weekIndex == 0 && dayIndex == 0 ? past.note : nil
                    )
                    day.sortOrder = dayIndex
                    day.iterationIndex = 0
                    day.status = entry.isSkipped ? .skipped : .completed
                    day.cycle = cycle
                    cycle.days.append(day)
                    context.insert(day)
                    if !entry.isSkipped {
                        try addSlots(
                            entry.exercises ?? [], to: day, resolver: resolver, context: context, calendar: calendar
                        )
                    }
                }
            }
            // Frozen once the days are in: an estimate reads the block's own sets.
            block.plannedOneRepMaxes = InterchangeHistoryOneRepMaxes.pins(
                for: block, snapshots: snapshots, calendar: calendar
            )
            created.append(block)
        }
        return created
    }

    /// The history's new exercises, sorted behind the athlete's `existingCount` exercises and
    /// registered with `resolver`; the caller inserts them.
    private static func makeNewExercises(
        _ history: InterchangeHistoryPlan, after existingCount: Int, profile: AthleteProfile,
        categories: [ExerciseCategory], resolver: inout InterchangePlanImporter.Resolver
    ) -> [Exercise] {
        let ordered = InterchangePlanValidator.creationOrder(history.newExercises ?? [])
        return ordered.enumerated().map { offset, definition in
            let exercise = InterchangePlanImporter.makeExercise(definition, resolver: resolver, categories: categories)
            exercise.sortOrder = existingCount + offset
            exercise.profile = profile
            resolver.created[definition.key] = exercise
            return exercise
        }
    }

    /// A closed block starting on its first day; its weekdays are the ones its days fall on.
    private static func makeBlock(
        _ past: InterchangeHistoryPlan.Block, profile: AthleteProfile, calendar: Calendar
    ) -> TrainingBlock {
        let block = TrainingBlock()
        block.name = past.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let dates = past.weeks.flatMap(\.days).map { calendar.startOfDay(for: $0.date) }
        block.startDate = dates.min() ?? calendar.startOfDay(for: Date())
        block.defaultTrainingWeekdays = dates.map { calendar.component(.weekday, from: $0) }
        // Done training: closed, never in Planning, never the running block.
        block.isClosed = true
        block.profile = profile
        return block
    }

    /// One week as a cycle with a single iteration and no progression; the first is the root.
    private static func makeCycle(
        _ week: InterchangeHistoryPlan.Week, index weekIndex: Int, block: TrainingBlock, context: ModelContext
    ) -> TrainingCycle {
        let cycle = TrainingCycle()
        cycle.name = InterchangeHistoryValidator.HistoryRun.weekName(week, index: weekIndex)
        cycle.iterations = 1
        cycle.progressionType = .none
        cycle.sortOrder = weekIndex
        cycle.isRoot = weekIndex == 0
        cycle.isDeload = week.deload == true ? true : nil
        cycle.block = block
        block.cycles.append(cycle)
        context.insert(cycle)
        return cycle
    }

    private static func addSlots(
        _ slots: [InterchangeHistoryPlan.Slot], to day: TrainingDay, resolver: InterchangePlanImporter.Resolver,
        context: ModelContext, calendar: Calendar
    ) throws {
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day.date) ?? day.date
        var setCounter = 0
        for (index, slot) in slots.enumerated() {
            guard let exercise = resolver.exercise(exerciseId: slot.exerciseId, newExerciseKey: slot.newExerciseKey)
            else { throw InterchangePlanImporter.ImportError.exerciseMissing(slot.exerciseId ?? UUID()) }
            let planned = PlannedExercise()
            planned.exercise = exercise
            planned.sortOrder = index
            planned.note = slot.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            planned.updateSetPlans(slot.sets.map { setPlan(mirroring: $0, for: exercise) })
            planned.day = day
            day.exercises.append(planned)
            context.insert(planned)

            for (setIndex, performed) in slot.sets.enumerated() {
                let logged = loggedSet(performed, index: setIndex, for: exercise)
                logged.completedAt = noon.addingTimeInterval(Double(setCounter) * 60)
                setCounter += 1
                logged.exercise = planned
                planned.loggedSets.append(logged)
                context.insert(logged)
            }
        }
    }

    /// The plan row of a performed set: what was done, in the shape the planner stores it, but
    /// with the kg lifted kept for a lift the app plans against the 1RM too. Its planned weight
    /// would otherwise be computed from the block's 1RM and the RPE, a number nobody planned
    /// (and none at all without an RPE).
    static func setPlan(mirroring set: InterchangeHistoryPlan.PerformedSet, for exercise: Exercise) -> SetPlan {
        let row = InterchangePlan.PlannedSet(
            reps: set.reps, rpe: set.rpe ?? 0, weight: set.weight, durationSeconds: set.durationSeconds, isAMRAP: nil
        )
        return row.setPlan(target: exercise.target, load: exercise.load, plansAgainstOneRepMax: false)
    }

    /// The `LoggedSet` of a performed set: reps only for reps targets, a duration only for timed
    /// ones, kg only where the exercise carries weight.
    static func loggedSet(_ set: InterchangeHistoryPlan.PerformedSet, index: Int, for exercise: Exercise) -> LoggedSet {
        let logged = LoggedSet()
        logged.setIndex = index
        let isTime = exercise.target == .time
        logged.reps = isTime ? 0 : (set.reps ?? 0)
        logged.durationSeconds = isTime ? set.durationSeconds : nil
        logged.weight = exercise.load == .bodyweight ? 0 : (set.weight ?? 0)
        logged.rpe = set.rpe
        return logged
    }

    /// Every library id the file uses must still exist — checked before anything is inserted.
    private static func requireExisting(
        in history: InterchangeHistoryPlan, resolver: InterchangePlanImporter.Resolver
    ) throws {
        var ids = (history.newExercises ?? []).compactMap(\.oneRepMaxBaseExerciseId)
        ids += history.allDays.flatMap { $0.exercises ?? [] }.compactMap(\.exerciseId)
        if let missing = ids.first(where: { resolver.existing[$0] == nil }) {
            throw InterchangePlanImporter.ImportError.exerciseMissing(missing)
        }
    }
}
