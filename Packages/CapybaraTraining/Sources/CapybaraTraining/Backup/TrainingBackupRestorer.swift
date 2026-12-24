import Foundation
import SwiftData

/// Replaces the whole store with a `TrainingBackup` (issue #558). All or nothing: the backup is
/// checked first (one profile at least, no duplicate ids, every link pointing at a record in the
/// file), then every existing model is deleted and the backup's inserted, and one save commits
/// both. A failed save rolls the context back, so the store is either the backup or unchanged.
///
/// Issue #592: an imported activity's series isn't in the backup file. It comes from the same
/// activity already in the store (a restore of a copy taken before a restore; a series only ever
/// gets richer, issue #593, so the store's is the newest), else from `activitySeries` (the files
/// beside the backup, `TrainingBackupActivityFiles`, or beside the safety copies). An activity
/// whose series is in neither comes back with its summary only, flagged `seriesMissing`
/// (issue #637), so later backups keep expecting the file and the app fills it in once it can.
public enum TrainingBackupRestorer {

    public enum RestoreError: LocalizedError, Equatable {
        case noProfile
        case duplicateId(String)
        case brokenLink(String)

        public var errorDescription: String? {
            switch self {
            case .noProfile:
                String(localized: "The backup holds no athlete profile.")
            case .duplicateId(let kind), .brokenLink(let kind):
                String(localized: "The backup is damaged (\(kind)). Nothing was changed.")
            }
        }
    }

    /// Checks `backup` without touching any store.
    public static func validate(_ backup: TrainingBackup) throws {
        // Issue #579: the athlete's own profile must be there; coached athletes alone aren't enough.
        guard backup.profiles.contains(where: { $0.isCoachedAthlete != true }) else {
            throw RestoreError.noProfile
        }
        let profiles = try ids(backup.profiles.map(\.id), "profiles")
        let categories = try ids(backup.categories.map(\.id), "categories")
        let exercises = try ids(backup.exercises.map(\.id), "exercises")
        _ = try ids(backup.strengthSnapshots.map(\.id), "snapshots")
        let blocks = try ids(backup.blocks.map(\.id), "blocks")
        let cycles = try ids(backup.cycles.map(\.id), "cycles")
        let days = try ids(backup.days.map(\.id), "days")
        let planned = try ids(backup.plannedExercises.map(\.id), "planned exercises")
        _ = try ids(backup.loggedSets.map(\.id), "sets")
        _ = try ids((backup.activities ?? []).map(\.id), "activities")

        try links(backup.profiles.flatMap(\.exerciseIds), in: exercises, "profile exercises")
        try links(backup.profiles.flatMap(\.categoryIds), in: categories, "profile categories")
        try links(backup.categories.map(\.profileId), in: profiles, "category profile")
        try links(backup.categories.map(\.parentId), in: categories, "category parent")
        try acyclic(backup.categories)
        try links(backup.exercises.map(\.profileId), in: profiles, "exercise profile")
        try links(backup.exercises.map(\.categoryId), in: categories, "exercise category")
        try links(backup.strengthSnapshots.map(\.profileId), in: profiles, "snapshot profile")
        try links(backup.blocks.map(\.profileId), in: profiles, "block profile")
        try links(backup.cycles.map(\.blockId), in: blocks, "cycle block")
        try links(backup.days.map(\.cycleId), in: cycles, "day cycle")
        try links(backup.plannedExercises.map(\.dayId), in: days, "planned day")
        try links(backup.plannedExercises.map(\.exerciseId), in: exercises, "planned exercise")
        try links(backup.plannedExercises.map(\.loggedExerciseId), in: exercises, "logged exercise")
        try links(backup.loggedSets.map(\.exerciseId), in: planned, "set exercise")
    }

    /// Replaces everything in `context`'s store with `backup` and saves. Throws, with the context
    /// rolled back, when the backup is invalid or the save fails. `activitySeries` holds the
    /// activities' series read from beside the backup, by activity id. Returns the activities
    /// that came back without the series the backup expected (issue #637).
    @discardableResult
    public static func restore(
        _ backup: TrainingBackup, into context: ModelContext, activitySeries: [UUID: Data] = [:]
    ) throws -> Set<UUID> {
        try validate(backup)
        do {
            let series = try keptSeries(for: backup, in: context).merging(activitySeries) { kept, _ in kept }
            try deleteAll(in: context)
            insert(backup, into: context)
            insertActivities(backup.activities ?? [], series: series, into: context)
            try context.saveChangesOrThrow()
            return backup.activityIDsWithSeries.subtracting(series.keys)
        } catch {
            context.rollback()
            throw error
        }
    }

    /// Issue #637: the activities whose series a restore of `backup` would not find, neither in
    /// `activitySeries` (read from beside it) nor in the store — what the confirmation warns of.
    public static func activitiesMissingSeries(
        for backup: TrainingBackup, activitySeries: [UUID: Data], in context: ModelContext
    ) throws -> Set<UUID> {
        let missing = backup.activityIDsWithSeries.subtracting(activitySeries.keys)
        guard !missing.isEmpty else { return [] }
        return missing.subtracting(try keptSeries(for: backup, in: context).keys)
    }

    // MARK: - Steps

    /// The series of the store's activities that `backup` brings back, read before they are
    /// deleted.
    private static func keptSeries(for backup: TrainingBackup, in context: ModelContext) throws -> [UUID: Data] {
        try TrainingBackupActivityFiles.series(ids: backup.activityIDsWithSeries, in: context)
    }

    private static func deleteAll(in context: ModelContext) throws {
        try context.fetch(FetchDescriptor<ExternalActivity>()).forEach { context.delete($0) }
        // Leaves first, so no cascade has to reach anything still to be deleted.
        try context.fetch(FetchDescriptor<LoggedSet>()).forEach { context.delete($0) }
        try context.fetch(FetchDescriptor<PlannedExercise>()).forEach { context.delete($0) }
        try context.fetch(FetchDescriptor<TrainingDay>()).forEach { context.delete($0) }
        try context.fetch(FetchDescriptor<TrainingCycle>()).forEach { context.delete($0) }
        try context.fetch(FetchDescriptor<TrainingBlock>()).forEach { context.delete($0) }
        try context.fetch(FetchDescriptor<StrengthSnapshot>()).forEach { context.delete($0) }
        try context.fetch(FetchDescriptor<Exercise>()).forEach { context.delete($0) }
        try context.fetch(FetchDescriptor<ExerciseCategory>()).forEach { context.delete($0) }
        try context.fetch(FetchDescriptor<AthleteProfile>()).forEach { context.delete($0) }
    }

    // One straight pass per model type; splitting it would only scatter the id maps.
    // swiftlint:disable:next function_body_length cyclomatic_complexity
    private static func insert(_ backup: TrainingBackup, into context: ModelContext) {
        var profiles: [UUID: AthleteProfile] = [:]
        for record in backup.profiles {
            let model = AthleteProfile()
            model.id = record.id
            model.name = record.name
            model.createdAt = record.createdAt
            model.sortOrder = record.sortOrder
            model.trainingRootCategoryId = record.trainingRootCategoryId
            model.powerProfileData = record.powerProfileData
            model.powerProfileHistoryData = record.powerProfileHistoryData
            model.customRideTemplatesData = record.customRideTemplatesData
            model.focusHistoryData = record.focusHistoryData
            model.isCoachedAthlete = record.isCoachedAthlete ?? false
            model.exportAccentRaw = record.exportAccentRaw ?? ""
            context.insert(model)
            profiles[record.id] = model
        }

        var categories: [UUID: ExerciseCategory] = [:]
        for record in backup.categories {
            let model = ExerciseCategory()
            model.id = record.id
            model.name = record.name
            model.colorHex = record.colorHex
            model.sortOrder = record.sortOrder
            context.insert(model)
            model.profile = record.profileId.flatMap { profiles[$0] }
            categories[record.id] = model
        }
        for record in backup.categories {
            categories[record.id]?.parent = record.parentId.flatMap { categories[$0] }
        }

        var exercises: [UUID: Exercise] = [:]
        for record in backup.exercises {
            let model = Exercise()
            model.id = record.id
            model.name = record.name
            model.sortOrder = record.sortOrder
            model.kindRaw = record.kindRaw
            model.measurementTargetRaw = record.measurementTargetRaw
            model.loadModeRaw = record.loadModeRaw
            model.oneRMBaseExerciseId = record.oneRMBaseExerciseId
            model.oneRMFactor = record.oneRMFactor
            model.strainFactor = record.strainFactor
            model.weightStepKg = record.weightStepKg
            model.muscleSharesData = record.muscleSharesData
            model.catalogKey = record.catalogKey
            context.insert(model)
            model.profile = record.profileId.flatMap { profiles[$0] }
            model.category = record.categoryId.flatMap { categories[$0] }
            exercises[record.id] = model
        }

        // The profile's own lists: only what setting the child's `profile` didn't already add.
        for record in backup.profiles {
            guard let profile = profiles[record.id] else { continue }
            for id in record.exerciseIds where !profile.exercises.contains(where: { $0.id == id }) {
                if let exercise = exercises[id] { profile.exercises.append(exercise) }
            }
            for id in record.categoryIds where !profile.categories.contains(where: { $0.id == id }) {
                if let category = categories[id] { profile.categories.append(category) }
            }
        }

        for record in backup.strengthSnapshots {
            let model = StrengthSnapshot()
            model.id = record.id
            model.effectiveDate = record.effectiveDate
            model.oneRepMaxesData = record.oneRepMaxesData
            model.oneRMSourcesData = record.oneRMSourcesData
            context.insert(model)
            model.profile = record.profileId.flatMap { profiles[$0] }
        }

        var blocks: [UUID: TrainingBlock] = [:]
        for record in backup.blocks {
            let model = TrainingBlock()
            model.id = record.id
            model.name = record.name
            model.startDate = record.startDate
            model.createdAt = record.createdAt
            model.sortOrder = record.sortOrder
            model.isArchived = record.isArchived
            model.isClosed = record.isClosed
            model.isPlanningFinished = record.isPlanningFinished
            model.holdsFreeRides = record.holdsFreeRides
            model.repeatedFromBlockId = record.repeatedFromBlockId
            model.defaultTrainingWeekdaysRawValue = record.defaultTrainingWeekdaysRawValue
            model.plannedOneRepMaxesData = record.plannedOneRepMaxesData
            model.pinsBeforeAdoptionData = record.pinsBeforeAdoptionData
            context.insert(model)
            model.profile = record.profileId.flatMap { profiles[$0] }
            blocks[record.id] = model
        }

        var cycles: [UUID: TrainingCycle] = [:]
        for record in backup.cycles {
            let model = TrainingCycle()
            model.id = record.id
            model.name = record.name
            model.sortOrder = record.sortOrder
            model.iterations = record.iterations
            model.progressionRawValue = record.progressionRawValue
            model.progressionData = record.progressionData
            model.accessoryProgressionRawValue = record.accessoryProgressionRawValue
            model.accessoryProgressionData = record.accessoryProgressionData
            model.generatedFromCycleId = record.generatedFromCycleId
            model.isRoot = record.isRoot
            model.rideScalePercent = record.rideScalePercent
            model.isDeload = record.isDeload
            model.deloadPlanData = record.deloadPlanData
            context.insert(model)
            model.block = record.blockId.flatMap { blocks[$0] }
            cycles[record.id] = model
        }

        var days: [UUID: TrainingDay] = [:]
        for record in backup.days {
            let model = TrainingDay()
            model.id = record.id
            model.date = record.date
            model.sortOrder = record.sortOrder
            model.note = record.note
            model.statusRawValue = record.statusRawValue
            model.iterationIndex = record.iterationIndex
            model.durationSeconds = record.durationSeconds
            model.averageSetGapSeconds = record.averageSetGapSeconds
            model.setGapSampleCount = record.setGapSampleCount
            model.timeToFirstSetSeconds = record.timeToFirstSetSeconds
            model.startedAt = record.startedAt
            model.fitSharedAt = record.fitSharedAt
            model.calendarEventIdentifier = record.calendarEventIdentifier
            model.sessionTypeRaw = record.sessionTypeRaw
            model.rideName = record.rideName
            model.rideSegmentsData = record.rideSegmentsData
            model.rideResultData = record.rideResultData
            model.rideSamplesData = record.rideSamplesData
            model.rideScalingData = record.rideScalingData
            model.rideFormChangesData = record.rideFormChangesData
            model.rideTemplateId = record.rideTemplateId
            model.ridePlanPercent = record.ridePlanPercent
            model.rideOriginRaw = record.rideOriginRaw
            model.plannedStartMinute = record.plannedStartMinute
            context.insert(model)
            model.cycle = record.cycleId.flatMap { cycles[$0] }
            days[record.id] = model
        }

        var planned: [UUID: PlannedExercise] = [:]
        for record in backup.plannedExercises {
            let model = PlannedExercise()
            model.id = record.id
            model.sortOrder = record.sortOrder
            model.exerciseNameSnapshot = record.exerciseNameSnapshot
            model.plannedSets = record.plannedSets
            model.plannedReps = record.plannedReps
            model.targetRPE = record.targetRPE
            model.plannedWeightManual = record.plannedWeightManual
            model.plannedDurationManual = record.plannedDurationManual
            model.setPlansData = record.setPlansData
            model.note = record.note
            model.statusRawValue = record.statusRawValue
            model.dailyFormDecisionRawValue = record.dailyFormDecisionRawValue
            model.deletedExerciseMeasureRaw = record.deletedExerciseMeasureRaw
            context.insert(model)
            model.exercise = record.exerciseId.flatMap { exercises[$0] }
            model.loggedExercise = record.loggedExerciseId.flatMap { exercises[$0] }
            model.day = record.dayId.flatMap { days[$0] }
            planned[record.id] = model
        }

        for record in backup.loggedSets {
            let model = LoggedSet()
            model.id = record.id
            model.setIndex = record.setIndex
            model.reps = record.reps
            model.weight = record.weight
            model.rpe = record.rpe
            model.durationSeconds = record.durationSeconds
            model.completedAt = record.completedAt
            model.planSetIndex = record.planSetIndex
            context.insert(model)
            model.exercise = record.exerciseId.flatMap { planned[$0] }
        }
    }

    private static func insertActivities(
        _ records: [TrainingBackup.Activity], series: [UUID: Data], into context: ModelContext
    ) {
        for record in records {
            let model = ExternalActivity()
            model.id = record.id
            model.sourceRaw = record.sourceRaw
            model.fileFormatRaw = record.fileFormatRaw
            model.sportRaw = record.sportRaw
            model.name = record.name
            model.notes = record.notes
            model.startDate = record.startDate
            model.elapsedSeconds = record.elapsedSeconds
            model.movingSeconds = record.movingSeconds
            model.distanceMeters = record.distanceMeters
            model.ascentMeters = record.ascentMeters
            model.averagePower = record.averagePower
            model.maxPower = record.maxPower
            model.averageHeartRate = record.averageHeartRate
            model.maxHeartRate = record.maxHeartRate
            model.averageCadence = record.averageCadence
            model.calories = record.calories
            model.sourceFileName = record.sourceFileName
            model.externalID = record.externalID
            model.importedAt = record.importedAt
            model.replaceSeries(record.hasSeries ? series[record.id] : nil)
            model.seriesMissing = record.hasSeries && model.seriesData == nil
            context.insert(model)
        }
    }

    // MARK: - Checks

    /// Issue #891: no category is its own ancestor; a loop would hang every walk up the tree.
    private static func acyclic(_ categories: [TrainingBackup.Category]) throws {
        let parents = Dictionary(categories.map { ($0.id, $0.parentId) }) { first, _ in first }
        for category in categories {
            var seen: Set<UUID> = [category.id]
            var parent = category.parentId
            while let current = parent {
                guard seen.insert(current).inserted else { throw RestoreError.brokenLink("category parent") }
                parent = parents[current].flatMap { $0 }
            }
        }
    }

    private static func ids(_ list: [UUID], _ kind: String) throws -> Set<UUID> {
        let set = Set(list)
        guard set.count == list.count else { throw RestoreError.duplicateId(kind) }
        return set
    }

    private static func links(_ list: [UUID?], in known: Set<UUID>, _ kind: String) throws {
        let intact = list.allSatisfy { id in id.map { known.contains($0) } ?? true }
        guard intact else { throw RestoreError.brokenLink(kind) }
    }

    private static func links(_ list: [UUID], in known: Set<UUID>, _ kind: String) throws {
        try links(list.map(Optional.some), in: known, kind)
    }
}
