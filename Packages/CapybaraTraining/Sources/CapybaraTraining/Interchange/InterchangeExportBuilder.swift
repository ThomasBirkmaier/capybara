import Foundation

/// Maps the SwiftData graph onto the `InterchangeExport` value (issue #441). Pure: takes the
/// own profile plus unpredicated query results, filters them to that profile in memory (the
/// CLAUDE.md "no `@Query` predicates on optional relationships" pattern), and reads every value
/// through the models' existing accessors (`resolvedSetPlans`, `effectiveExercise`, `isSkipped`,
/// `lifecycleCandidate`, …) — nothing is recomputed here beyond the two documented per-day
/// conveniences, which reuse the app's own aggregates.
///
/// Output order is deterministic — every sort ends on the id (`uuidString`) as the final
/// tiebreak, so even equal sort orders can't reorder between runs — and an unchanged graph always
/// encodes to a byte-identical file.
public enum InterchangeExportBuilder {

    /// The file-level info fields that don't come from the SwiftData graph.
    nonisolated public struct Metadata: Equatable, Sendable {
        public var exportedAt: Date
        public var appVersion: String
        public var unitPreference: UnitSystem

        public init(exportedAt: Date, appVersion: String, unitPreference: UnitSystem) {
            self.exportedAt = exportedAt
            self.appVersion = appVersion
            self.unitPreference = unitPreference
        }
    }

    /// `activities` (issue #592) are the imported ones; they belong to the own profile, so a
    /// coached athlete's export never carries them.
    public static func build(
        profile: AthleteProfile,
        exercises: [Exercise],
        snapshots: [StrengthSnapshot],
        blocks: [TrainingBlock],
        activities: [ExternalActivity] = [],
        metadata: Metadata
    ) -> InterchangeExport {
        let ownExercises = exercises
            .filter { $0.profile?.id == profile.id }
            .sorted { ($0.sortOrder, $0.name, $0.id.uuidString) < ($1.sortOrder, $1.name, $1.id.uuidString) }
        let ownSnapshots = snapshots
            .filter { $0.profile?.id == profile.id }
            .sorted { ($0.effectiveDate, $0.id.uuidString) < ($1.effectiveDate, $1.id.uuidString) }
        let ownBlocks = blocks
            .filter { $0.profile?.id == profile.id }
            .sorted {
                ($0.startDate, $0.sortOrder, $0.id.uuidString) < ($1.startDate, $1.sortOrder, $1.id.uuidString)
            }
        let load = TrainingLoad.overview(
            profile: profile, blocks: ownBlocks,
            activities: profile.isCoachedAthlete ? [] : activities,
            exercises: ownExercises, snapshots: ownSnapshots, now: metadata.exportedAt
        )
        // Issue #734: the athlete's load curves, learned once for the whole file.
        let curves = LoadCurves.learned(from: ownExercises)
        let ownActivities = profile.isCoachedAthlete ? [] : activities
        // Issue #748: the running FTP estimate, worked out once for the profile and the focus.
        let threshold = ThresholdEstimate.standing(
            profile: profile, days: ownBlocks.flatMap(\.allDays), activities: ownActivities,
            now: metadata.exportedAt, withSeries: false
        )

        return InterchangeExport(
            exportedAt: metadata.exportedAt,
            appVersion: metadata.appVersion,
            unitPreference: metadata.unitPreference,
            profile: profileRecord(
                profile, threshold: threshold, curves: curves,
                factors: FactorEstimate.variationFactors(ownExercises, curves: curves), now: metadata.exportedAt
            ),
            exercises: ownExercises.map { exerciseRecord($0, library: ownExercises) },
            rideTemplates: RideLibrary.templates + profile.customRideTemplates,
            oneRepMaxHistory: ownSnapshots.map { snapshotRecord($0) },
            blocks: ownBlocks.map { blockRecord($0) },
            weeklySeries: InterchangeWeeklySeries.build(
                blocks: ownBlocks, exercises: ownExercises, snapshots: ownSnapshots, curves: curves
            ),
            activities: profile.isCoachedAthlete ? nil : activityRecords(
                activities,
                timeline: PowerProfileTimeline(
                    profile: profile, days: ownBlocks.flatMap(\.allDays), activities: activities
                )
            ),
            trainingLoad: InterchangeTrainingLoad.full(load),
            focus: focusSection(
                profile, exercises: ownExercises, snapshots: ownSnapshots, blocks: ownBlocks, load: load,
                curves: curves, threshold: threshold, now: metadata.exportedAt
            )
        )
    }

    /// The profile with its power values, their history (issue #631) and the running FTP estimate
    /// (`threshold`, issue #712: `ThresholdEstimate.standing` of the profile's days and
    /// activities without the series), the learned load curves (issue #734) and the variations'
    /// learned factors (issue #735).
    static func profileRecord(
        _ profile: AthleteProfile, threshold: ThresholdEstimate.Standing,
        curves: LoadCurves = .standard, factors: [UUID: FactorEstimate.VariationFactor] = [:], now: Date
    ) -> InterchangeExport.Profile {
        InterchangeExport.Profile(
            id: profile.id, name: profile.name, createdAt: profile.createdAt,
            power: profile.powerProfile.map(InterchangeExport.PowerValues.init),
            maxHeartRate: profile.powerProfile?.maxHeartRate,
            coached: profile.isCoachedAthlete ? true : nil,
            thresholdHeartRate: profile.powerProfile?.value(.thresholdHeartRate),
            powerHistory: powerHistory(profile),
            thresholdEstimate: InterchangeExport.ThresholdEstimateRecord(threshold, now: now),
            loadCurves: InterchangeExport.LoadCurveRecord.records(curves),
            learnedFactors: InterchangeExport.LearnedFactorRecord.records(factors)
        )
    }

    /// Issue #658: the context file's `focus` section of the profile, with the standing of every
    /// main lift (as the Progress tab reads it: the running estimate as "now" and, since #745, its
    /// highest state as the best, the estimated 1RMs without deload weeks for the recent value)
    /// and the bike (since #748 "now" from the running FTP estimate `threshold`, when the heart
    /// rate places it).
    static func focusSection( // swiftlint:disable:this function_parameter_count
        _ profile: AthleteProfile, exercises: [Exercise], snapshots: [StrengthSnapshot], blocks: [TrainingBlock],
        load: TrainingLoad.Overview, curves: LoadCurves = .standard, threshold: ThresholdEstimate.Standing? = nil,
        now: Date
    ) -> InterchangeFocusSection {
        let lifts = exercises.filter { $0.kind == .mainLift }
        let history = profile.focusHistory
        return InterchangeFocusSection.make(
            current: history.current, inForce: history.inForce(on: now),
            mainLifts: lifts.map { (id: $0.id, name: $0.name) },
            liftSamples: ProgressTrend.liftSamples(
                lifts: lifts, blocks: blocks, allMetrics: exercises, snapshots: snapshots, curves: curves
            ),
            liftEstimates: FocusStanding.liftEstimates(lifts, curves: curves, now: now),
            rides: load.rideBests.compactMap { best in
                best.twentyMinutes.map { FocusStanding.RideMark(date: best.date, twentyMinutes: $0) }
            },
            rideEstimate: threshold.flatMap { FocusStanding.RideEstimate($0) },
            weeks: load.weeks.map(FocusStanding.WeekCounts.init),
            now: now, calendar: TrainingLoad.weekCalendar
        )
    }

    // MARK: - Imported activities

    /// The profile's history (issue #631); nil without an entry.
    static func powerHistory(_ profile: AthleteProfile) -> [InterchangeExport.PowerHistoryEntry]? {
        let entries = profile.powerProfileHistory.entries
        return entries.isEmpty ? nil : entries.map(InterchangeExport.PowerHistoryEntry.init)
    }

    /// Oldest first; nil when there are none, so the files leave the table out. A ride carries
    /// the profile values of its day from `timeline` (issue #631).
    static func activityRecords(
        _ activities: [ExternalActivity], timeline: PowerProfileTimeline? = nil
    ) -> [InterchangeExport.Activity]? {
        guard !activities.isEmpty else { return nil }
        return activities
            .sorted { ($0.startDate, $0.id.uuidString) < ($1.startDate, $1.id.uuidString) }
            .map { activity in
                let then = activity.sport.isCycling ? timeline?.profile(at: activity.startDate) : nil
                let estimated = [PowerProfile.Value.threshold, .maxHeartRate, .thresholdHeartRate]
                    .filter { then?.isEstimated($0) == true }
                return InterchangeExport.Activity(
                    id: activity.id, start: activity.startDate, sport: activity.sport, name: activity.name,
                    note: activity.notes, elapsedSeconds: activity.elapsedSeconds,
                    movingSeconds: activity.movingSeconds, distanceMeters: activity.distanceMeters,
                    ascentMeters: activity.ascentMeters, averagePower: activity.averagePower,
                    maxPower: activity.maxPower, averageHeartRate: activity.averageHeartRate,
                    maxHeartRate: activity.maxHeartRate, averageCadence: activity.averageCadence,
                    calories: activity.calories, source: activity.source,
                    thresholdWattsThen: then?.profile.value(.threshold),
                    maxHeartRateThen: then?.profile.value(.maxHeartRate),
                    thresholdHeartRateThen: then?.profile.value(.thresholdHeartRate),
                    estimatedThen: estimated.isEmpty ? nil : estimated
                )
            }
    }

    // MARK: - Library

    static func exerciseRecord(_ exercise: Exercise, library: [Exercise]) -> InterchangeExport.ExerciseRecord {
        InterchangeExport.ExerciseRecord(
            id: exercise.id,
            name: exercise.name,
            catalogKey: exercise.catalogKey,
            kind: exercise.kind,
            target: exercise.target,
            load: exercise.load,
            muscleShares: exercise.muscleSharesBySlug,
            categoryName: exercise.category?.name,
            oneRepMaxBaseExerciseId: exercise.oneRMBaseExerciseId,
            oneRepMaxFactor: exercise.oneRMFactor,
            weightStepKg: exercise.weightStepKg,
            systemicLoad: Strain.effectiveFactor(for: exercise, allMetrics: library)
        )
    }

    static func snapshotRecord(_ snapshot: StrengthSnapshot) -> InterchangeExport.OneRepMaxSnapshot {
        let sources = snapshot.oneRMSources
        let values = snapshot.oneRepMaxes
            .sorted { $0.key.uuidString < $1.key.uuidString }
            .map { exerciseId, value in
                InterchangeExport.OneRepMaxValue(
                    exerciseId: exerciseId, valueKg: value, source: (sources[exerciseId] ?? .entered).exported
                )
            }
        return InterchangeExport.OneRepMaxSnapshot(
            id: snapshot.id, effectiveDate: snapshot.effectiveDate, values: values
        )
    }

    // MARK: - Block tree

    static func blockStatus(_ block: TrainingBlock) -> InterchangeExport.BlockStatus {
        let candidate = block.lifecycleCandidate
        if BlockLifecycle.isClosed(candidate) { return .closed }
        return BlockLifecycle.isInPlanning(candidate) ? .planning : .active
    }

    static func blockRecord(_ block: TrainingBlock) -> InterchangeExport.Block {
        let pins = block.plannedOneRepMaxes
            .sorted { $0.key.uuidString < $1.key.uuidString }
            .map { InterchangeExport.PlannedOneRepMax(exerciseId: $0.key, valueKg: $0.value) }
        return InterchangeExport.Block(
            id: block.id,
            name: block.name,
            startDate: block.startDate,
            createdAt: block.createdAt,
            status: blockStatus(block),
            isArchived: block.isArchived,
            trainingWeekdays: block.defaultTrainingWeekdays,
            plannedOneRepMaxes: pins,
            cycles: block.cycles
                .sorted { ($0.sortOrder, $0.id.uuidString) < ($1.sortOrder, $1.id.uuidString) }
                .map { cycleRecord($0) },
            holdsFreeRides: block.holdsFreeRides ? true : nil
        )
    }

    static func cycleRecord(_ cycle: TrainingCycle) -> InterchangeExport.Cycle {
        InterchangeExport.Cycle(
            id: cycle.id,
            name: cycle.name,
            sortOrder: cycle.sortOrder,
            iterations: cycle.iterations,
            isRoot: cycle.isRoot,
            generatedFromCycleId: cycle.generatedFromCycleId,
            progression: InterchangeExport.Progression(
                type: cycle.progressionType, config: cycle.progressionConfig
            ),
            accessoryProgression: InterchangeExport.Progression(
                type: cycle.accessoryProgressionType, config: cycle.accessoryProgressionConfig
            ),
            rideScalePercent: cycle.rideScalePercent,
            deload: cycle.isDeload,
            days: cycle.days
                .sorted { ($0.sortOrder, $0.id.uuidString) < ($1.sortOrder, $1.id.uuidString) }
                .map { dayRecord($0) }
        )
    }

    static func dayRecord(_ day: TrainingDay) -> InterchangeExport.Day {
        let slots = day.exercises
            .sorted { ($0.sortOrder, $0.id.uuidString) < ($1.sortOrder, $1.id.uuidString) }
        return InterchangeExport.Day(
            id: day.id,
            date: day.date,
            sortOrder: day.sortOrder,
            iterationIndex: day.iterationIndex,
            sessionType: day.isCycling
                ? InterchangeExport.Day.cyclingSessionType : InterchangeExport.Day.strengthSessionType,
            status: day.status,
            note: day.note,
            startedAt: day.startedAt,
            durationSeconds: day.durationSeconds,
            timeToFirstSetSeconds: day.timeToFirstSetSeconds,
            averageSetGapSeconds: day.averageSetGapSeconds,
            setGapSampleCount: day.setGapSampleCount,
            tonnageKg: day.loggedTonnage,
            performedSetCount: slots.reduce(0) { $0 + $1.performedSets.count },
            exercises: slots.map { slotRecord($0) },
            cycling: InterchangeRidePlan.plan(of: day),
            startTime: day.scheduledStartMinute.map(PlannedStartTime.text)
        )
    }

    static func slotRecord(_ slot: PlannedExercise) -> InterchangeExport.ExerciseSlot {
        // Issue #1114: sets of a deleted substitute go out under its name, not the plan's exercise.
        let plannedId = slot.deletedExerciseMeasure == nil ? slot.exercise?.id : nil
        let loggedId = slot.loggedExercise?.id
        let target = slot.effectiveExercise?.target ?? .reps
        let plannedSets = slot.resolvedSetPlans.enumerated().map { index, plan in
            InterchangeExport.PlannedSet(
                setIndex: index,
                reps: plan.reps,
                rpe: plan.rpe,
                weight: plan.weight,
                durationSeconds: plan.durationSeconds,
                isAMRAP: plan.isAMRAP(for: target)
            )
        }
        let loggedSets = slot.loggedSets
            .sorted { ($0.setIndex, $0.id.uuidString) < ($1.setIndex, $1.id.uuidString) }
            .map { set in
                InterchangeExport.LoggedSet(
                    setIndex: set.setIndex,
                    reps: set.reps,
                    weight: set.weight,
                    rpe: set.rpe,
                    durationSeconds: set.durationSeconds,
                    completedAt: set.completedAt,
                    isSkipped: set.isSkipped
                )
            }
        return InterchangeExport.ExerciseSlot(
            id: slot.id,
            sortOrder: slot.sortOrder,
            exerciseId: plannedId,
            loggedExerciseId: loggedId == plannedId ? nil : loggedId,
            exerciseName: slot.displayName,
            status: slot.status,
            note: slot.note,
            plannedSets: plannedSets,
            loggedSets: loggedSets,
            dailyForm: slot.dailyFormDecision?.rawValue
        )
    }
}
