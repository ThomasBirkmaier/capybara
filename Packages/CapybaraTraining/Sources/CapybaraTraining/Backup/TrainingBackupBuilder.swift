import Foundation
import SwiftData
import os

/// Reads every model of the store into a `TrainingBackup` (issue #558). Runs on the main actor
/// (SwiftData); the result is a `Sendable` value that can be encoded and written elsewhere.
public enum TrainingBackupBuilder {

    /// `settings` and `appliedDataFixes` (issue #637) come from the app's `UserDefaults`, which
    /// the package doesn't read.
    public static func build(
        context: ModelContext, createdAt: Date = Date(), appVersion: String,
        settings: TrainingBackup.Settings? = nil, appliedDataFixes: [String]? = nil
    ) throws -> TrainingBackup {
        let profiles = try context.fetch(FetchDescriptor<AthleteProfile>())
        let categories = try context.fetch(FetchDescriptor<ExerciseCategory>())
        let exercises = try context.fetch(FetchDescriptor<Exercise>())
        let snapshots = try context.fetch(FetchDescriptor<StrengthSnapshot>())
        let blocks = try context.fetch(FetchDescriptor<TrainingBlock>())
        let cycles = try context.fetch(FetchDescriptor<TrainingCycle>())
        let days = try context.fetch(FetchDescriptor<TrainingDay>())
        let planned = try context.fetch(FetchDescriptor<PlannedExercise>())
        let sets = try context.fetch(FetchDescriptor<LoggedSet>())
        let activities = try context.fetch(FetchDescriptor<ExternalActivity>())
        return TrainingBackup(
            createdAt: createdAt,
            appVersion: appVersion,
            profiles: profiles.map { record($0) },
            categories: categories.map { record($0) },
            exercises: exercises.map { record($0) },
            strengthSnapshots: snapshots.map { record($0) },
            blocks: blocks.map { record($0) },
            cycles: cycles.map { record($0) },
            days: days.map { record($0) },
            plannedExercises: planned.map { record($0) },
            loggedSets: sets.map { record($0) },
            activities: activities.map { record($0) },
            settings: settings,
            appliedDataFixes: appliedDataFixes
        )
    }

    /// A save landed while `buildInSteps` was reading: what it read so far may not fit together.
    public struct Interrupted: Error {}

    /// Issue #895 (review L20): what `buildInSteps` read fails the check a restore makes (a link
    /// to an entry it didn't read, say, because a change wasn't saved yet). Written, it would be a
    /// backup that can't be restored, so it isn't; the caller builds again later.
    nonisolated public struct Inconsistent: LocalizedError {
        public let reason: any Error

        public var errorDescription: String? {
            String(localized: "The data read for the backup didn't fit together (\(reason.localizedDescription)).")
        }
    }

    /// The same backup as `build`, read in steps of `step` models with a pause for the main actor
    /// between them (performance review H5), so a frame of the screen after "Finish" isn't held up
    /// for the whole store. Any save of a model context while it reads throws `Interrupted`: the
    /// read wouldn't be one consistent state (a deleted day's sets, say), and a model deleted by
    /// that save mustn't be touched. A backup that still fails the restore's check throws
    /// `Inconsistent` (issue #895). The caller then backs up later. `afterPause` runs after each
    /// pause, for tests.
    public static func buildInSteps(
        context: ModelContext, createdAt: Date = Date(), appVersion: String,
        settings: TrainingBackup.Settings? = nil, appliedDataFixes: [String]? = nil, step: Int = 400,
        afterPause: (() -> Void)? = nil
    ) async throws -> TrainingBackup {
        let saved = OSAllocatedUnfairLock(initialState: false)
        let store = ObjectIdentifier(context.container)
        // Synchronous (`queue: nil`), so the flag is up before this task runs again. Any context
        // of the same container counts (the plan importers save through their own).
        let observer = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave, object: nil, queue: nil
        ) { note in
            guard let other = note.object as? ModelContext, ObjectIdentifier(other.container) == store else { return }
            saved.withLock { $0 = true }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        var counted = 0
        func pause() async throws {
            counted += 1
            guard counted % max(1, step) == 0 else { return }
            await Task.yield()
            afterPause?()
            if saved.withLock({ $0 }) || Task.isCancelled { throw Interrupted() }
        }
        func records<Model: PersistentModel, Record>(
            _ type: Model.Type, _ make: (Model) -> Record
        ) async throws -> [Record] {
            let models = try context.fetch(FetchDescriptor<Model>())
            var result: [Record] = []
            result.reserveCapacity(models.count)
            for model in models {
                result.append(make(model))
                try await pause()
            }
            await Task.yield()
            if saved.withLock({ $0 }) || Task.isCancelled { throw Interrupted() }
            return result
        }

        let profiles = try await records(AthleteProfile.self) { record($0) }
        let categories = try await records(ExerciseCategory.self) { record($0) }
        let exercises = try await records(Exercise.self) { record($0) }
        let snapshots = try await records(StrengthSnapshot.self) { record($0) }
        let blocks = try await records(TrainingBlock.self) { record($0) }
        let cycles = try await records(TrainingCycle.self) { record($0) }
        let days = try await records(TrainingDay.self) { record($0) }
        let planned = try await records(PlannedExercise.self) { record($0) }
        let sets = try await records(LoggedSet.self) { record($0) }
        let activities = try await records(ExternalActivity.self) { record($0) }
        return try checked(TrainingBackup(
            createdAt: createdAt, appVersion: appVersion,
            profiles: profiles, categories: categories, exercises: exercises,
            strengthSnapshots: snapshots, blocks: blocks, cycles: cycles, days: days,
            plannedExercises: planned, loggedSets: sets, activities: activities,
            settings: settings, appliedDataFixes: appliedDataFixes
        ))
    }

    /// Issue #895: a backup the restore would refuse is never written.
    private static func checked(_ backup: TrainingBackup) throws -> TrainingBackup {
        do {
            try TrainingBackupRestorer.validate(backup)
        } catch {
            throw Inconsistent(reason: error)
        }
        return backup
    }

    static func record(_ model: AthleteProfile) -> TrainingBackup.Profile {
        .init(
            id: model.id, name: model.name, createdAt: model.createdAt, sortOrder: model.sortOrder,
            trainingRootCategoryId: model.trainingRootCategoryId,
            powerProfileData: model.powerProfileData,
            powerProfileHistoryData: model.powerProfileHistoryData,
            customRideTemplatesData: model.customRideTemplatesData,
            focusHistoryData: model.focusHistoryData,
            isCoachedAthlete: model.isCoachedAthlete,
            exportAccentRaw: model.exportAccentRaw,
            exerciseIds: model.exercises.map(\.id),
            categoryIds: model.categories.map(\.id)
        )
    }

    static func record(_ model: ExerciseCategory) -> TrainingBackup.Category {
        .init(
            id: model.id, name: model.name, colorHex: model.colorHex, sortOrder: model.sortOrder,
            profileId: model.profile?.id, parentId: model.parent?.id
        )
    }

    static func record(_ model: Exercise) -> TrainingBackup.ExerciseRecord {
        .init(
            id: model.id, name: model.name, sortOrder: model.sortOrder, kindRaw: model.kindRaw,
            measurementTargetRaw: model.measurementTargetRaw, loadModeRaw: model.loadModeRaw,
            oneRMBaseExerciseId: model.oneRMBaseExerciseId, oneRMFactor: model.oneRMFactor,
            strainFactor: model.strainFactor, weightStepKg: model.weightStepKg,
            muscleSharesData: model.muscleSharesData, catalogKey: model.catalogKey,
            profileId: model.profile?.id, categoryId: model.category?.id
        )
    }

    static func record(_ model: StrengthSnapshot) -> TrainingBackup.Snapshot {
        .init(
            id: model.id, effectiveDate: model.effectiveDate,
            oneRepMaxesData: model.oneRepMaxesData, oneRMSourcesData: model.oneRMSourcesData,
            profileId: model.profile?.id
        )
    }

    static func record(_ model: TrainingBlock) -> TrainingBackup.Block {
        .init(
            id: model.id, name: model.name, startDate: model.startDate, createdAt: model.createdAt,
            sortOrder: model.sortOrder, isArchived: model.isArchived, isClosed: model.isClosed,
            isPlanningFinished: model.isPlanningFinished, holdsFreeRides: model.holdsFreeRides,
            repeatedFromBlockId: model.repeatedFromBlockId,
            defaultTrainingWeekdaysRawValue: model.defaultTrainingWeekdaysRawValue,
            plannedOneRepMaxesData: model.plannedOneRepMaxesData,
            pinsBeforeAdoptionData: model.pinsBeforeAdoptionData,
            profileId: model.profile?.id
        )
    }

    static func record(_ model: TrainingCycle) -> TrainingBackup.Cycle {
        .init(
            id: model.id, name: model.name, sortOrder: model.sortOrder, iterations: model.iterations,
            progressionRawValue: model.progressionRawValue, progressionData: model.progressionData,
            accessoryProgressionRawValue: model.accessoryProgressionRawValue,
            accessoryProgressionData: model.accessoryProgressionData,
            generatedFromCycleId: model.generatedFromCycleId, isRoot: model.isRoot,
            rideScalePercent: model.rideScalePercent, isDeload: model.isDeload,
            deloadPlanData: model.deloadPlanData, blockId: model.block?.id
        )
    }

    static func record(_ model: TrainingDay) -> TrainingBackup.Day {
        .init(
            id: model.id, date: model.date, sortOrder: model.sortOrder, note: model.note,
            statusRawValue: model.statusRawValue, iterationIndex: model.iterationIndex,
            durationSeconds: model.durationSeconds, averageSetGapSeconds: model.averageSetGapSeconds,
            setGapSampleCount: model.setGapSampleCount, timeToFirstSetSeconds: model.timeToFirstSetSeconds,
            startedAt: model.startedAt, fitSharedAt: model.fitSharedAt,
            calendarEventIdentifier: model.calendarEventIdentifier,
            sessionTypeRaw: model.sessionTypeRaw, rideName: model.rideName,
            rideSegmentsData: model.rideSegmentsData, rideResultData: model.rideResultData,
            rideSamplesData: model.rideSamplesData, rideScalingData: model.rideScalingData,
            rideFormChangesData: model.rideFormChangesData, rideTemplateId: model.rideTemplateId,
            ridePlanPercent: model.ridePlanPercent, rideOriginRaw: model.rideOriginRaw,
            plannedStartMinute: model.plannedStartMinute, cycleId: model.cycle?.id
        )
    }

    static func record(_ model: PlannedExercise) -> TrainingBackup.Planned {
        .init(
            id: model.id, sortOrder: model.sortOrder,
            exerciseId: model.exercise?.id, loggedExerciseId: model.loggedExercise?.id,
            exerciseNameSnapshot: model.exerciseNameSnapshot,
            plannedSets: model.plannedSets, plannedReps: model.plannedReps, targetRPE: model.targetRPE,
            plannedWeightManual: model.plannedWeightManual, plannedDurationManual: model.plannedDurationManual,
            setPlansData: model.setPlansData, note: model.note, statusRawValue: model.statusRawValue,
            dailyFormDecisionRawValue: model.dailyFormDecisionRawValue,
            deletedExerciseMeasureRaw: model.deletedExerciseMeasureRaw, dayId: model.day?.id
        )
    }

    static func record(_ model: LoggedSet) -> TrainingBackup.SetRecord {
        .init(
            id: model.id, setIndex: model.setIndex, reps: model.reps, weight: model.weight,
            rpe: model.rpe, durationSeconds: model.durationSeconds, completedAt: model.completedAt,
            planSetIndex: model.planSetIndex, exerciseId: model.exercise?.id
        )
    }

    /// Issue #592: the summary only; the series goes into its own file
    /// (`TrainingBackupActivityFiles`).
    static func record(_ model: ExternalActivity) -> TrainingBackup.Activity {
        .init(
            id: model.id, sourceRaw: model.sourceRaw, fileFormatRaw: model.fileFormatRaw,
            sportRaw: model.sportRaw, name: model.name, notes: model.notes, startDate: model.startDate,
            elapsedSeconds: model.elapsedSeconds, movingSeconds: model.movingSeconds,
            distanceMeters: model.distanceMeters, ascentMeters: model.ascentMeters,
            averagePower: model.averagePower, maxPower: model.maxPower,
            averageHeartRate: model.averageHeartRate, maxHeartRate: model.maxHeartRate,
            averageCadence: model.averageCadence, calories: model.calories,
            sourceFileName: model.sourceFileName, externalID: model.externalID,
            importedAt: model.importedAt,
            // Issue #637: a series still missing since a restore stays expected.
            hasSeries: model.seriesData != nil || model.seriesMissing
        )
    }
}

/// Issue #895: how the automatic backup carries on after a build that gave it nothing to write.
nonisolated public struct TrainingBackupBuildRetries: Sendable {
    /// Retries in a row before it waits for the next occasion.
    public static let limit = 3

    nonisolated public enum Next: Equatable, Sendable {
        /// Build again after a short pause.
        case retry
        /// Leave the change pending for the next occasion.
        case wait
        /// As `wait`, and show the error: the last build read data that didn't fit together.
        case report
    }

    private var count = 0

    public init() {}

    /// After a build that a save interrupted or whose data didn't fit together (`inconsistent`):
    /// try again, up to `limit` times in a row. A save interrupting each one only leaves the
    /// change pending; data that still doesn't fit is shown, since it won't mend by itself.
    public mutating func next(inconsistent: Bool) -> Next {
        guard count < Self.limit else {
            count = 0
            return inconsistent ? .report : .wait
        }
        count += 1
        return .retry
    }

    /// A build gave a backup to write.
    public mutating func succeeded() {
        count = 0
    }
}
