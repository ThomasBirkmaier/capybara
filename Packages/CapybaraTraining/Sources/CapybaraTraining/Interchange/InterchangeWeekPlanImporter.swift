import Foundation
import SwiftData

/// Applies a validated week plan to the store (issue #518). All or nothing: right before writing,
/// the whole plan is validated again against the store as it is now — a day trained, moved or
/// edited between the preview and "Apply" rejects it, and nothing is written. Only the named days'
/// dates and notes change, and the 1RM factors of the adjusted variations (issue #603); nothing is
/// created or deleted.
@MainActor
public enum InterchangeWeekPlanImporter {

    nonisolated public enum ImportError: LocalizedError, Equatable {
        /// The data changed since the preview; the plan was not applied.
        case noLongerValid([InterchangePlanIssue])

        public var errorDescription: String? {
            switch self {
            case .noLongerValid(let issues):
                let first = issues.first?.line ?? ""
                return "The week plan no longer fits the data on this iPhone and wasn't applied. \(first)"
            }
        }
    }

    /// The phone's view of the profile's blocks for `InterchangeWeekPlanValidator`. `athlete`
    /// (issue #579) makes the plan's `athleteId` checked against that profile.
    /// `exercises` (issue #603) is the whole store's; the profile's are picked here.
    /// `withContent` (issue #762) adds what each day plans, the old side of a revision's preview.
    public static func state(
        blocks: [TrainingBlock], profileID: UUID?, athlete: InterchangeAthlete? = nil, exercises: [Exercise] = [],
        withContent: Bool = false
    ) -> InterchangeWeekPlanState {
        let own = blocks.filter { $0.profile?.id == profileID && !$0.holdsFreeRides }
        let lastLogged = own
            .flatMap(\.allDays)
            .flatMap(\.exercises)
            .flatMap(\.loggedSets)
            .compactMap(\.completedAt)
            .max()
        return InterchangeWeekPlanState(
            blocks: own.map { block in
                InterchangeWeekPlanState.Block(
                    id: block.id,
                    name: block.name,
                    isOpen: BlockLifecycle.isOpen(block.lifecycleCandidate),
                    weeks: block.sortedCycles.map { cycle in
                        InterchangeWeekPlanState.Week(
                            id: cycle.id, name: cycle.name,
                            days: cycle.sortedDays.map { dayState($0, withContent: withContent) },
                            rideScalePercent: cycle.rideScalePercent,
                            isProtected: !BlockPlanner.canDeleteCycle(cycle, in: block),
                            generatedFromWeekId: cycle.generatedFromCycleId
                        )
                    },
                    pinnedOneRepMaxIDs: Set(block.plannedOneRepMaxes.keys),
                    hasPendingWeeks: BlockPlanner.pendingIterationCount(in: block) > 0
                )
            },
            lastLoggedSetAt: lastLogged,
            athlete: athlete,
            exercises: InterchangePlanLibrary.exerciseInfos(exercises.filter { $0.profile?.id == profileID })
        )
    }

    /// Re-validates `validated.plan` against the store's current data and, when it still holds,
    /// writes the new dates, notes and 1RM factors in one save. Like the other importers it works in
    /// its own context and throws when the save fails, so nothing half-applied lingers in the main
    /// context and the plan file stays where it is (review L3). After the save the main context
    /// reads the changed days and exercises again (issue #692). Returns the block's id.
    @discardableResult
    public static func apply(
        _ validated: InterchangeValidatedWeekPlan, profileID: UUID?, container: ModelContainer,
        now: Date = Date(), calendar: Calendar = .current
    ) throws -> UUID {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let blocks = try context.fetch(FetchDescriptor<TrainingBlock>())
        let exercises = try context.fetch(FetchDescriptor<Exercise>()).filter { $0.profile?.id == profileID }
        let current = state(blocks: blocks, profileID: profileID, exercises: exercises)
        let recheck = InterchangeWeekPlanValidator.validate(
            validated.plan, state: current, now: now, calendar: calendar
        )
        guard case .valid(let fresh) = recheck else {
            if case .invalid(let errors, _) = recheck { throw ImportError.noLongerValid(errors) }
            throw ImportError.noLongerValid([])
        }
        guard let block = blocks.first(where: { $0.id == fresh.plan.blockId }) else {
            throw ImportError.noLongerValid([])
        }
        let days = Dictionary(block.allDays.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Every target resolves before anything is written.
        let targets = try fresh.changes.map { change -> (TrainingDay, InterchangeValidatedWeekPlan.Change) in
            guard let day = days[change.dayId] else { throw ImportError.noLongerValid([]) }
            return (day, change)
        }
        // The values the preview showed (old and new), so a value edited in the app since then
        // fails the check instead of becoming the new "old" one (issue #862).
        do {
            try InterchangeExerciseAdjustments.apply(
                validated.factorChanges,
                to: Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            )
        } catch InterchangeExerciseAdjustments.AdjustmentError.changedSincePreview(let name) {
            throw ImportError.noLongerValid([.error(
                .adjustmentNotVariation, path: name, "This exercise changed since the preview."
            )])
        }
        for (day, change) in targets {
            if change.movesDate { WeekPlan.move(day, to: change.newDate, calendar: calendar) }
            if let note = change.newNote { day.note = note }
            if change.changesStart { day.plannedStartMinute = change.newStartMinute }
        }
        try context.saveChangesOrThrow()
        // Issue #692: the main context holds these days and exercises with their old values.
        container.rereadInMainContext(TrainingDay.self)
        if !validated.factorChanges.isEmpty { container.rereadInMainContext(Exercise.self) }
        return block.id
    }

    /// A stored ride result locks the day even after a reopen; the export says so with
    /// `cycling.resultKept`, so the MCP server locks the same days (review L2).
    static func dayState(_ day: TrainingDay, withContent: Bool = false) -> InterchangeWeekPlanState.Day {
        let hasLog = day.rideResult != nil
            || day.exercises.flatMap(\.loggedSets).contains(where: \.holdsRecordedValue)
        let record = InterchangeExportBuilder.dayRecord(day)
        let checksum = InterchangeDayChecksum.checksum(of: record)
        let legacy = InterchangeDayChecksum.legacyChecksum(of: record)
        var state = InterchangeWeekPlanState.Day(
            id: day.id, date: day.date, status: day.status, isStarted: day.startedAt != nil,
            hasLog: hasLog, isCycling: day.isCycling, rideName: day.isCycling ? day.rideName : nil,
            note: day.note, checksum: checksum,
            exerciseIDs: day.sortedExercises.compactMap { $0.effectiveExercise?.id },
            content: withContent ? InterchangePlanLibrary.ExistingBlock.dayLine(day) : nil
        )
        state.legacyChecksum = legacy == checksum ? nil : legacy
        state.startMinute = day.plannedStartMinute
        return state
    }
}
