import Foundation
import SwiftData

/// Logs a validated training log (issue #589) into the open days of its week, as if the athlete
/// had logged the sheet in the app: each day gets its date (moved when trained on another day),
/// the sheet's note appended to its note, its sets as logged `LoggedSet`s and the status
/// `.completed` (or `.skipped`). Statistics, personal bests, the e1RM history and the export read
/// them like any logged set.
///
/// All or nothing: right before writing, the whole log is validated again against the store as it
/// is now — a day trained or started between the preview and "Log" rejects it and nothing is
/// written. Nothing logged is ever touched: the validator only lets days through that hold no
/// recorded value, and the importer only removes their empty, pre-created rows.
///
/// - A sheet exercise is matched to the first not yet matched exercise of the day that is
///   performed as the same library exercise (its substitute, where one is set); one the day
///   doesn't plan becomes a log-only extra, as "+ Exercise" in the session — exactly the
///   validator's `isExtra`. Planned exercises the sheet leaves out stay without sets.
/// - The sheet has no clock: every set gets its day at noon, one minute apart in sheet order.
@MainActor
public enum InterchangeTrainingLogImporter {

    nonisolated public enum ImportError: LocalizedError, Equatable {
        /// The data changed since the preview; nothing was logged.
        case noLongerValid([InterchangePlanIssue])
        case saveFailed(String)

        public var errorDescription: String? {
            switch self {
            case .noLongerValid(let issues):
                let first = issues.first?.line ?? ""
                return "The sheet no longer fits the data on this iPhone and wasn't logged. \(first)"
            case .saveFailed(let reason):
                return "The sheet couldn't be saved: \(reason)"
            }
        }
    }

    /// The validator's inputs for `profile`, from the store as it is now.
    public static func inputs(
        for profile: AthleteProfile, context: ModelContext
    ) throws -> (state: InterchangeWeekPlanState, library: InterchangePlanLibrary) {
        let blocks = try context.fetch(FetchDescriptor<TrainingBlock>())
        let state = InterchangeWeekPlanImporter.state(
            blocks: blocks, profileID: profile.id, athlete: InterchangeAthlete(profile)
        )
        let library = InterchangePlanLibrary.make(
            profile: profile,
            exercises: try context.fetch(FetchDescriptor<Exercise>()),
            categories: try context.fetch(FetchDescriptor<ExerciseCategory>()),
            blocks: blocks,
            snapshots: try context.fetch(FetchDescriptor<StrengthSnapshot>())
        )
        return (state, library)
    }

    /// Re-validates `validated.log` for the profile `profileID` against the store as it is now
    /// and, when it still holds, logs it in one save — in a dedicated `ModelContext`, so a failure
    /// abandons only that context and leaves the store as it was. Returns the block's id.
    @discardableResult
    public static func apply(
        _ validated: InterchangeValidatedTrainingLog, profileID: UUID, container: ModelContainer,
        now: Date = Date(), calendar: Calendar = .current
    ) throws -> UUID {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        guard let profile = try context.fetch(FetchDescriptor<AthleteProfile>()).first(where: { $0.id == profileID })
        else { throw InterchangePlanImporter.ImportError.profileMissing }
        let (state, library) = try inputs(for: profile, context: context)
        let recheck = InterchangeTrainingLogValidator.validate(
            validated.log, state: state, library: library, now: now, calendar: calendar
        )
        guard let fresh = recheck.validatedLog else { throw ImportError.noLongerValid(recheck.errors) }
        let blocks = try context.fetch(FetchDescriptor<TrainingBlock>())
        guard let block = blocks.first(where: { $0.id == fresh.log.blockId && $0.profile?.id == profile.id })
        else { throw ImportError.noLongerValid([]) }
        let days = Dictionary(block.allDays.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let exercises = try context.fetch(FetchDescriptor<Exercise>()).filter { $0.profile?.id == profile.id }
        let byID = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Every target resolves before anything is written.
        let targets = try fresh.days.map { entry -> (TrainingDay, InterchangeValidatedTrainingLog.Day) in
            guard let day = days[entry.dayId] else { throw ImportError.noLongerValid([]) }
            for exercise in entry.exercises where byID[exercise.exerciseId] == nil {
                throw ImportError.noLongerValid([])
            }
            return (day, entry)
        }
        for (day, entry) in targets {
            log(entry, into: day, library: byID, context: context, calendar: calendar)
        }
        do {
            try context.saveChangesOrThrow()
        } catch {
            throw ImportError.saveFailed(error.localizedDescription)
        }
        // Issue #692: the main context holds these days, their exercises and their rows as they
        // were before the sheet.
        container.rereadInMainContext(TrainingDay.self)
        container.rereadInMainContext(PlannedExercise.self)
        container.rereadInMainContext(LoggedSet.self)
        return block.id
    }

    // MARK: - Writing

    private static func log(
        _ entry: InterchangeValidatedTrainingLog.Day, into day: TrainingDay, library: [UUID: Exercise],
        context: ModelContext, calendar: Calendar
    ) {
        if entry.movesDate { WeekPlan.move(day, to: entry.date, calendar: calendar) }
        if let note = entry.note {
            day.note = appendedNote(day.note, note)
        }
        if entry.isSkipped {
            markSkipped(day)
            return
        }
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day.date) ?? day.date
        var unmatched = day.sortedExercises
        var nextSortOrder = (day.sortedExercises.last?.sortOrder ?? -1) + 1
        var setCounter = 0
        for written in entry.exercises {
            guard let exercise = library[written.exerciseId] else { continue }
            let slot: PlannedExercise
            if let index = unmatched.firstIndex(where: { Self.matches($0, exerciseID: written.exerciseId) }) {
                slot = unmatched.remove(at: index)
            } else {
                slot = extra(exercise, sortOrder: nextSortOrder, on: day, context: context)
                nextSortOrder += 1
            }
            if let note = written.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                slot.note = appendedNote(slot.note, note)
            }
            // Only empty, pre-created rows can be here (the validator refuses a day with a value).
            let empties = slot.loggedSets.filter { !$0.holdsRecordedValue }
            slot.loggedSets.removeAll { !$0.holdsRecordedValue }
            for empty in empties { context.delete(empty) }
            // The validator checked the sets against this exercise, and the slot performs it.
            for (setIndex, values) in written.sets.enumerated() {
                let set = InterchangeHistoryImporter.loggedSet(values.performed, index: setIndex, for: exercise)
                set.completedAt = noon.addingTimeInterval(Double(setCounter) * 60)
                setCounter += 1
                set.exercise = slot
                slot.loggedSets.append(set)
                context.insert(set)
            }
            if slot.status == .skipped { slot.status = .planned }
        }
        day.status = .completed
    }

    /// As `SessionLogStore.skip`: a skipped session has no duration or start.
    private static func markSkipped(_ day: TrainingDay) {
        day.durationSeconds = nil
        day.timeToFirstSetSeconds = nil
        day.averageSetGapSeconds = nil
        day.setGapSampleCount = nil
        day.startedAt = nil
        day.status = .skipped
    }

    /// A log-only extra exercise at the end of the day, as `SessionLogStore.addExtra`.
    private static func extra(
        _ exercise: Exercise, sortOrder: Int, on day: TrainingDay, context: ModelContext
    ) -> PlannedExercise {
        let slot = PlannedExercise()
        slot.exercise = exercise
        slot.sortOrder = sortOrder
        slot.day = day
        day.exercises.append(slot)
        context.insert(slot)
        return slot
    }

    /// The exercise the slot performs: its substitute where one is set, as in the validator's
    /// `InterchangeWeekPlanState.Day.exerciseIDs`.
    private static func matches(_ slot: PlannedExercise, exerciseID: UUID) -> Bool {
        slot.effectiveExercise?.id == exerciseID
    }

    nonisolated static func appendedNote(_ existing: String, _ addition: String) -> String {
        let trimmed = existing.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? addition : trimmed + "\n" + addition
    }

    // MARK: - New 1RMs

    /// The new 1RM each main lift's best written set implies, by the same test the session's
    /// record prompt uses (`OneRepMax.newRecord`: RPE ≥ 7, at most 8 reps, beating the current
    /// tracked max; and clearing the bar of the lift's history as of before the set's day,
    /// `OneRepMaxEstimate.RecordHistory.bar`). One offer per lift, the highest; the preview offers
    /// to adopt them, as the session would after the set.
    public static func recordCandidates(
        _ validated: InterchangeValidatedTrainingLog, profile: AthleteProfile, context: ModelContext,
        increment: Double, oneRMIncrement: Double = WeightSuggestion.plateIncrement, now: Date = Date()
    ) -> [SessionLogStore.OneRepMaxPR] {
        guard let all = try? context.fetch(FetchDescriptor<Exercise>()),
              let snapshots = try? context.fetch(FetchDescriptor<StrengthSnapshot>()) else { return [] }
        let metrics = all.filter { $0.profile?.id == profile.id }
        let own = snapshots.filter { $0.profile?.id == profile.id }
        let snapshot = PhysiologyResolver.snapshot(for: now, in: own)
        var best: [UUID: SessionLogStore.OneRepMaxPR] = [:]
        var order: [UUID] = []
        for day in validated.days where !day.isSkipped {
            // Issue #734: the athlete's curves as of before the day, as the session reads them.
            let curves = LoadCurves.learned(from: metrics, before: day.date)
            for exercise in day.exercises {
                guard let metric = metrics.first(where: { $0.id == exercise.exerciseId }),
                      metric.kind == .mainLift, metric.isLoaded,
                      let current = OneRepMax.effective(for: metric, allMetrics: metrics, snapshot: snapshot)
                else { continue }
                let bar = OneRepMaxEstimate.recordHistory(for: metric, curves: curves).bar(
                    tracked: current, source: snapshot?.oneRMSources[metric.id], before: day.date
                )
                for set in exercise.sets {
                    guard let weight = set.weight, let reps = set.reps, let rpe = set.rpe,
                          let value = OneRepMax.newRecord(
                              weight: weight, reps: reps, rpe: rpe, bar: bar,
                              increment: metric.resolvedWeightStepKg(global: increment), oneRMIncrement: oneRMIncrement
                          ),
                          value > (best[metric.id]?.newValue ?? 0)
                    else { continue }
                    if best[metric.id] == nil { order.append(metric.id) }
                    best[metric.id] = SessionLogStore.OneRepMaxPR(
                        exerciseId: metric.id, exerciseName: metric.name, newValue: value, currentValue: current,
                        sourceWeight: weight, sourceReps: reps, sourceRPE: rpe, sourceDate: day.date
                    )
                }
            }
        }
        return order.compactMap { best[$0] }
    }
}
