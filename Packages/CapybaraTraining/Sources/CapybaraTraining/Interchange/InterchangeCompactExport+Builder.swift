import Foundation

/// Derives the two v2 files from the full v1 snapshot (issue #507). Pure and deterministic: the
/// same snapshot and generation always encode to the same bytes.
nonisolated extension InterchangeCompactExport {

    /// The history file: every block and every 1RM snapshot of `snapshot`.
    public static func history(from snapshot: InterchangeExport, generation: Int) -> History {
        History(
            generation: generation,
            exportedAt: snapshot.exportedAt,
            appVersion: snapshot.appVersion,
            unitPreference: snapshot.unitPreference,
            profile: snapshot.profile,
            exercises: exerciseRows(snapshot.exercises),
            muscleShares: muscleShares(snapshot.exercises),
            oneRepMaxHistory: snapshot.oneRepMaxHistory.map { record in
                OneRepMaxSnapshot(
                    id: record.id,
                    effectiveDate: record.effectiveDate,
                    values: record.values.map { value in
                        [.string(value.exerciseId.uuidString), .number(value.valueKg), .string(value.source.rawValue)]
                    }
                )
            },
            blocks: snapshot.blocks.map(block),
            activities: activityRows(snapshot.activities),
            activityNotes: activityNotes(snapshot.activities),
            trainingLoad: snapshot.trainingLoad?.history(weeksBefore: historySeriesCutoff(snapshot.exportedAt)),
            weeklySeries: snapshot.weeklySeries?.weeks { $0 < historySeriesCutoff(snapshot.exportedAt) }
        )
    }

    /// The context file: what planning needs, small enough for a conversation.
    public static func context(
        from snapshot: InterchangeExport, generation: Int, historyGeneration: Int?, historyCurrent: Bool
    ) -> Context {
        Context(
            generation: generation,
            exportedAt: snapshot.exportedAt,
            appVersion: snapshot.appVersion,
            unitPreference: snapshot.unitPreference,
            profile: snapshot.profile,
            historyGeneration: historyGeneration,
            historyCurrent: historyCurrent,
            oneRepMaxes: currentOneRepMaxRows(snapshot),
            exercises: exerciseRows(snapshot.exercises),
            muscleShares: muscleShares(snapshot.exercises),
            categories: Array(Set(snapshot.exercises.compactMap(\.categoryName)))
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending },
            rideTemplates: snapshot.rideTemplates ?? [],
            blocks: contextBlocks(snapshot.blocks).map(block),
            weeklySeries: snapshot.weeklySeries?.weeks { $0 >= contextSeriesCutoff(snapshot.exportedAt) },
            activities: activityRows(contextActivities(snapshot)),
            activityNotes: activityNotes(contextActivities(snapshot)),
            trainingLoad: snapshot.trainingLoad?.context(
                sessionsSince: snapshot.exportedAt.addingTimeInterval(-TimeInterval(contextActivityDays) * 86_400),
                weeksSince: contextSeriesCutoff(snapshot.exportedAt)
            ),
            focus: snapshot.focus
        )
    }

    // MARK: - Selection

    /// Active and planning blocks, plus the training block that started last among the closed ones
    /// (archived or not). Keeps the snapshot's order (by start date). Review import 5: the
    /// free-rides container is closed too and starts on its first ride, but it is no training block.
    static func contextBlocks(_ blocks: [InterchangeExport.Block]) -> [InterchangeExport.Block] {
        let lastClosed = blocks.last { $0.status == .closed && $0.holdsFreeRides != true }?.id
        return blocks.filter { $0.status != .closed || $0.id == lastClosed }
    }

    /// The newest value of every exercise across all snapshots (by effective date, a later
    /// snapshot wins; the snapshot list is sorted by effective date), sorted by exercise id.
    static func currentOneRepMaxRows(_ snapshot: InterchangeExport) -> [[Cell]] {
        var latest: [UUID: (value: InterchangeExport.OneRepMaxValue, since: Date)] = [:]
        for record in snapshot.oneRepMaxHistory {
            for value in record.values {
                latest[value.exerciseId] = (value, record.effectiveDate)
            }
        }
        return latest
            .sorted { $0.key.uuidString < $1.key.uuidString }
            .map { _, entry in
                [
                    .string(entry.value.exerciseId.uuidString),
                    .number(entry.value.valueKg),
                    .string(entry.value.source.rawValue),
                    .string(InterchangeExportEncoder.formatDate(entry.since))
                ]
            }
    }

    /// Issue #592: the imported activities that started in the `contextActivityDays` before the
    /// export.
    static func contextActivities(_ snapshot: InterchangeExport) -> [InterchangeExport.Activity]? {
        let cutoff = snapshot.exportedAt.addingTimeInterval(-TimeInterval(contextActivityDays) * 86_400)
        return snapshot.activities?.filter { $0.start >= cutoff }
    }

    // MARK: - Rows

    /// Rows as in `Columns.activities`; nil for none.
    static func activityRows(_ activities: [InterchangeExport.Activity]?) -> [[Cell]]? {
        guard let activities, !activities.isEmpty else { return nil }
        return activities.map { activity in
            [
                .string(activity.id.uuidString),
                .string(InterchangeExportEncoder.formatDate(activity.start)),
                .string(activity.sport.rawValue),
                .string(activity.name),
                .number(activity.movingSeconds.map { $0.rounded() }),
                .number(activity.elapsedSeconds.rounded()),
                .number(activity.distanceMeters.map { ($0 / 10).rounded() / 100 }),
                .number(activity.ascentMeters.map { $0.rounded() }),
                .number(activity.averagePower.map(Double.init)),
                .number(activity.maxPower.map(Double.init)),
                .number(activity.averageHeartRate.map(Double.init)),
                .number(activity.maxHeartRate.map(Double.init)),
                .number(activity.averageCadence.map(Double.init)),
                .number(activity.calories.map(Double.init)),
                .string(activity.source.rawValue),
                .number(activity.thresholdWattsThen.map(Double.init)),
                .number(activity.maxHeartRateThen.map(Double.init)),
                .number(activity.thresholdHeartRateThen.map(Double.init)),
                .text(activity.estimatedThen.map { $0.map(\.rawValue).joined(separator: ",") })
            ]
        }
    }

    /// Activity id → description, for those that have one; nil for none.
    static func activityNotes(_ activities: [InterchangeExport.Activity]?) -> [String: String]? {
        let notes = (activities ?? [])
            .filter { !$0.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { ($0.id.uuidString, $0.note) }
        return notes.isEmpty ? nil : Dictionary(notes, uniquingKeysWith: { first, _ in first })
    }

    static func exerciseRows(_ exercises: [InterchangeExport.ExerciseRecord]) -> [[Cell]] {
        exercises.map { exercise in
            [
                .string(exercise.id.uuidString),
                .string(exercise.name),
                .string(exercise.kind.rawValue),
                .string(exercise.target.rawValue),
                .string(exercise.load.rawValue),
                .uuid(exercise.oneRepMaxBaseExerciseId),
                .number(exercise.oneRepMaxFactor),
                .text(exercise.categoryName),
                .text(exercise.catalogKey),
                // The exercise's own weight step (issue #510); null = the app's global step.
                .number(exercise.weightStepKg),
                // Issue #862: the resolved systemic load per hard set; null for movement exercises.
                .number(exercise.systemicLoad)
            ]
        }
    }

    static func muscleShares(_ exercises: [InterchangeExport.ExerciseRecord]) -> [String: [String: Double]] {
        Dictionary(
            exercises.filter { !$0.muscleShares.isEmpty }.map { ($0.id.uuidString, $0.muscleShares) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    static func block(_ block: InterchangeExport.Block) -> Block {
        let pins = Dictionary(
            block.plannedOneRepMaxes.compactMap { pin in
                rounded(pin.valueKg, decimals: 3).map { (pin.exerciseId.uuidString, $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )
        return Block(
            id: block.id,
            name: block.name,
            startDate: block.startDate,
            createdAt: block.createdAt,
            status: block.status,
            archived: block.isArchived ? true : nil,
            holdsFreeRides: block.holdsFreeRides == true ? true : nil,
            trainingWeekdays: block.trainingWeekdays,
            plannedOneRepMaxes: pins.isEmpty ? nil : pins,
            cycles: block.cycles.map(cycle)
        )
    }

    static func cycle(_ cycle: InterchangeExport.Cycle) -> Cycle {
        Cycle(
            id: cycle.id,
            name: cycle.name,
            iterations: cycle.iterations,
            isRoot: cycle.isRoot,
            generatedFromCycleId: cycle.generatedFromCycleId,
            progression: cycle.progression,
            accessoryProgression: cycle.accessoryProgression,
            rideScalePercent: cycle.rideScalePercent,
            deload: cycle.deload,
            days: cycle.days.map(day)
        )
    }

    static func day(_ day: InterchangeExport.Day) -> Day {
        let base = day.startedAt
            ?? day.exercises.flatMap(\.loggedSets).compactMap(\.completedAt).min()
        var cycling = day.cycling
        cycling?.result?.samples = nil
        return Day(
            id: day.id,
            date: day.date,
            iteration: day.iterationIndex,
            type: day.sessionType,
            status: day.status,
            note: day.note.isEmpty ? nil : day.note,
            startedAt: day.startedAt,
            logTimeBase: day.startedAt == nil ? base : nil,
            durationSeconds: rounded(day.durationSeconds),
            timeToFirstSetSeconds: rounded(day.timeToFirstSetSeconds),
            averageSetGapSeconds: rounded(day.averageSetGapSeconds),
            setGapSampleCount: day.setGapSampleCount,
            tonnageKg: day.tonnageKg > 0 ? rounded(day.tonnageKg) : nil,
            exercises: day.exercises.isEmpty ? nil : day.exercises.map { slot($0, timeBase: base) },
            cycling: cycling,
            checksum: InterchangeDayChecksum.checksum(of: day),
            startTime: day.startTime,
            ratedPerSet: ratedPerSet(day)
        )
    }

    /// Issue #1091: whether a strength day's logged sets are rated per set; nil for a day without
    /// logged sets or a ride.
    static func ratedPerSet(_ day: InterchangeExport.Day) -> Bool? {
        let stamps = day.exercises.flatMap(\.loggedSets).map(\.completedAt)
        guard day.cycling == nil, !stamps.isEmpty else { return nil }
        return SetPosition.isRatedPerSet(startedAt: day.startedAt, date: day.date, completedAt: stamps)
    }

    static func slot(_ slot: InterchangeExport.ExerciseSlot, timeBase: Date?) -> Slot {
        let plan: [[Cell]] = slot.plannedSets.map { set in
            [
                .int(set.reps), .number(set.rpe), .number(set.weight), .number(set.durationSeconds),
                .flag(set.isAMRAP)
            ]
        }
        let log: [[Cell]] = slot.loggedSets.map { set in
            var offset: Double?
            if let completed = set.completedAt, let timeBase {
                offset = completed.timeIntervalSince(timeBase).rounded()
            }
            return [
                .int(set.setIndex), .int(set.reps), .number(set.weight), .number(set.rpe),
                .number(set.durationSeconds), .number(offset), .flag(set.isSkipped)
            ]
        }
        return Slot(
            exerciseId: slot.exerciseId,
            loggedExerciseId: slot.loggedExerciseId,
            name: slot.exerciseId == nil ? slot.exerciseName : nil,
            status: slot.status,
            note: slot.note.isEmpty ? nil : slot.note,
            plan: plan,
            log: log.isEmpty ? nil : log,
            dailyForm: slot.dailyForm
        )
    }

    /// Rounded to `decimals` (one by default); nil for nil or a non-finite value.
    static func rounded(_ value: Double?, decimals: Int = 1) -> Double? {
        guard let value, value.isFinite else { return nil }
        let factor = pow(10, Double(decimals))
        return (value * factor).rounded() / factor
    }
}
