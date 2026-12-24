import CapybaraTraining
import Foundation

/// The plain-value inputs of the app's two plan validators, rebuilt from the context file, so a
/// plan is checked by exactly the rules the import applies (issues #442, #518). The app validates
/// again against its own store when it imports, so a file that changed on the phone since the
/// export is still caught there.
extension ExchangeData {

    /// `InterchangePlanLibrary` as the app builds it from the store.
    public var planLibrary: InterchangePlanLibrary {
        let infos: [InterchangePlanLibrary.ExerciseInfo] = exercises.compactMap { exercise in
            guard let kind = exercise.kind else { return nil }
            return InterchangePlanLibrary.ExerciseInfo(
                id: exercise.id, name: exercise.name, kind: kind,
                target: SetTarget(rawValue: exercise.targetRaw) ?? .default(for: kind),
                load: SetLoad(rawValue: exercise.loadRaw) ?? .default(for: kind),
                oneRepMaxBaseExerciseId: exercise.baseExerciseId,
                oneRepMaxFactor: exercise.oneRepMaxFactor,
                muscleShares: exercise.muscleShares,
                systemicLoad: exercise.systemicLoad
            )
        }
        let builtIn = Set(RideLibrary.templates.map(\.id))
        return InterchangePlanLibrary(
            exercises: infos,
            categoryNames: context.categories,
            lastLoggedSetAt: lastLoggedSetAt,
            oneRepMaxExerciseIDs: Set(oneRepMaxes.keys),
            customRideTemplates: context.rideTemplates.filter { !builtIn.contains($0.id) },
            powerProfile: powerProfile,
            athlete: athlete,
            blockSpans: blockSpans,
            plannedRideTemplateDays: InterchangePlanLibrary.plannedTemplateDays(
                context.blocks.filter { $0.status != .closed }.flatMap(\.cycles).flatMap(\.days)
                    .filter { Self.isRide($0) && $0.status == .planned && $0.startedAt == nil }
                    .compactMap { $0.cycling?.templateId }
            ),
            existingBlocks: existingBlocks,
            lastRiddenTargets: lastRiddenTargets
        )
    }

    /// Issue #1062: the newest ridden target per workout (the export's comparison code), from
    /// both files, as `InterchangePlanLibrary.lastRiddenTargets` builds it on the phone.
    public var lastRiddenTargets: [String: RideTargetCheck.Ridden] {
        RideTargetCheck.lastRidden(riddenTargets)
    }

    /// Every ride trained in Capybara with a result and a comparison code: code, when it was
    /// ridden, and its segments as ridden with the day's form taken out.
    var riddenTargets: [RideTargetCheck.RiddenRide] {
        blocks.flatMap(\.cycles).flatMap(\.days).compactMap { day in
            guard Self.isRide(day), day.status == .completed, let session = day.cycling,
                  let result = session.result, session.origin != .free,
                  let code = session.unitKey, !code.isEmpty else { return nil }
            return RideTargetCheck.RiddenRide(
                code: code, date: result.startedAt,
                segments: Self.segmentsWithoutForm(session, templates: context.rideTemplates)
            )
        }
    }

    /// A ridden ride's segments with the day's form (`result.scaling`) taken out of their ERG
    /// targets (issue #1062); a planned ride's as written.
    static func segmentsWithoutForm(
        _ session: InterchangeCyclingSession, templates: [RideTemplate]
    ) -> [RideSegment] {
        let references = session.templateId
            .flatMap { RideLibrary.template(id: $0, custom: templates) }?
            .segments.map { $0.power?.reference } ?? []
        let form = session.result?.scaling.map {
            DailyScaling(
                overallPercent: $0.overallPercent, sprintPercent: $0.sprintPercent,
                anaerobicPercent: $0.anaerobicPercent, mapPercent: $0.mapPercent,
                thresholdPercent: $0.thresholdPercent
            )
        }
        return RideTargetCheck.withoutForm(
            InterchangeRidePlan.segments(from: session), references: references, scaling: form
        )
    }

    /// Issue #720: every training block with whether a plan may replace it, by the rule of
    /// `TrainingBlock.planReplaceability`: open, and no day done, skipped or started, no ride
    /// result, no exercise done or skipped, no logged set holding a recorded value (issue #919).
    public var existingBlocks: [InterchangePlanLibrary.ExistingBlock] {
        trainingBlocks.map { block in
            let days = block.cycles.flatMap(\.days)
            let dates = days.map(\.date)
            let begun = days.contains { day in
                day.status != .planned || day.startedAt != nil || day.cycling?.result != nil
                    || day.cycling?.resultKept == true
                    || (day.exercises ?? []).contains { slot in
                        slot.status != .planned || loggedSets(slot).contains { Self.holdsRecordedValue($0) }
                    }
            }
            let replaceability: InterchangePlanLibrary.Replaceability =
                block.status == .closed ? .closed : begun ? .started : .replaceable
            return InterchangePlanLibrary.ExistingBlock(
                id: block.id, name: block.name, firstDay: dates.min() ?? block.startDate,
                lastDay: dates.max() ?? block.startDate, replaceability: replaceability
            )
        }
    }

    /// Issue #590: the span of every training block's strength days (context and history file), as
    /// `InterchangePlanLibrary.make` builds them on the phone — a history file may not overlap one.
    public var blockSpans: [InterchangePlanLibrary.BlockSpan] {
        trainingBlocks.compactMap { block in
            let days = block.cycles.flatMap(\.days).filter { !Self.isRide($0) }
            // Review import 4: a closed block holds only its trained days' dates, as on the phone.
            return InterchangePlanLibrary.BlockSpan.of(
                name: block.name, dates: days.map(\.date), id: block.id,
                closedWithTrainedDates: block.status == .closed
                    ? days.filter { day in
                        day.status != .planned || day.startedAt != nil
                            || (day.exercises ?? []).contains { slot in
                                loggedSets(slot).contains { Self.holdsRecordedValue($0) }
                            }
                    }.map(\.date) : nil
            )
        }
    }

    /// Issue #579: whose export this is, so a plan's `athleteId` is checked as the app checks it.
    public var athlete: InterchangeAthlete {
        InterchangeAthlete(
            id: context.profile.id, name: context.profile.name, isCoached: context.profile.coached == true
        )
    }

    /// `InterchangeWeekPlanState` for the blocks in the context file (the running, planned and last
    /// closed ones — a week plan may only change an open block).
    public var weekPlanState: InterchangeWeekPlanState {
        InterchangeWeekPlanState(
            // Without the free-rides container, as the app's `InterchangeWeekPlanImporter.state`.
            blocks: context.blocks.filter { $0.holdsFreeRides != true }.map { block in
                InterchangeWeekPlanState.Block(
                    id: block.id, name: block.name, isOpen: block.status != .closed,
                    weeks: block.cycles.map { cycle in
                        InterchangeWeekPlanState.Week(
                            id: cycle.id, name: cycle.name, days: cycle.days.map(dayState),
                            rideScalePercent: cycle.rideScalePercent,
                            // Issue #855: which weeks a revision may remove, as the app decides it.
                            isProtected: InterchangeWeekPlanState.Week.isProtected(
                                isRoot: cycle.isRoot, isGenerated: cycle.generatedFromCycleId != nil,
                                authoredRootFlags: block.cycles.filter { $0.generatedFromCycleId == nil }.map(\.isRoot)
                            ),
                            generatedFromWeekId: cycle.generatedFromCycleId
                        )
                    },
                    // Issue #762: what a revision of the block checks its main lifts and weeks against.
                    pinnedOneRepMaxIDs: Set((block.plannedOneRepMaxes ?? [:]).keys.compactMap(UUID.init(uuidString:))),
                    hasPendingWeeks: Self.hasPendingWeeks(block)
                )
            },
            lastLoggedSetAt: lastLoggedSetAt,
            athlete: athlete,
            // Issue #603: a week plan may adjust variations' factors.
            exercises: planLibrary.exercises
        )
    }

    /// Issue #762: `BlockPlanner.pendingIterationCount > 0` from the export — the last authored week
    /// repeats more often than weeks were generated from it, and it has days to repeat (#499).
    static func hasPendingWeeks(_ block: Block) -> Bool {
        guard let last = block.cycles.last(where: { $0.generatedFromCycleId == nil }),
              last.iterations > 1, !last.days.isEmpty else { return false }
        let generated = block.cycles.filter { $0.generatedFromCycleId == last.id }.count
        return last.iterations - 1 - generated > 0
    }

    /// The latest logged set across the context's blocks, never after the export itself (offsets are
    /// rounded to milliseconds).
    public var lastLoggedSetAt: Date? {
        let latest = context.blocks
            .flatMap(\.cycles)
            .flatMap(\.days)
            .flatMap { day in
                (day.exercises ?? []).flatMap { loggedSets($0) }.compactMap { Self.loggedAt($0, day: day) }
            }
            .max()
        return latest.map { min($0, context.exportedAt) }
    }

    var powerProfile: PowerProfile? {
        let profile = context.profile
        guard let power = profile.power else {
            guard profile.maxHeartRate != nil || profile.thresholdHeartRate != nil else { return nil }
            return PowerProfile(maxHeartRate: profile.maxHeartRate, thresholdHeartRate: profile.thresholdHeartRate)
        }
        return PowerProfile(
            sprintWatts: power.sprintWatts, anaerobicWatts: power.anaerobicWatts, mapWatts: power.mapWatts,
            thresholdWatts: power.thresholdWatts, maxHeartRate: profile.maxHeartRate, testedAt: power.testedAt,
            thresholdHeartRate: profile.thresholdHeartRate
        )
    }

    /// The app's `LoggedSet.holdsRecordedValue`: logged at a time, or carrying a weight or duration.
    /// A row the app laid out when the session was opened holds none (issue #919).
    static func holdsRecordedValue(_ set: Row) -> Bool {
        if let time = set.cell("t"), time != .null { return true }
        let weight = set.double("weightKg") ?? 0
        let duration = set.double("durationSeconds") ?? 0
        return weight > 0 || duration > 0
    }

    private func dayState(_ day: Day) -> InterchangeWeekPlanState.Day {
        let sets: [Row] = (day.exercises ?? []).flatMap { loggedSets($0) }
        let logged = sets.contains { Self.holdsRecordedValue($0) }
        let isRide = Self.isRide(day)
        var state = InterchangeWeekPlanState.Day(
            id: day.id, date: day.date, status: day.status, isStarted: day.startedAt != nil,
            // Review L2: a reopened ride keeps its result without exporting it (`resultKept`).
            hasLog: day.cycling?.result != nil || day.cycling?.resultKept == true || logged, isCycling: isRide,
            rideName: isRide ? day.cycling?.name : nil, note: day.note ?? "", checksum: day.checksum ?? "",
            exerciseIDs: (day.exercises ?? []).compactMap { $0.loggedExerciseId ?? $0.exerciseId }
        )
        // Issue #942: from the export's field, never from `date`, which the Mac reads in its own zone.
        state.startMinute = day.startTime.flatMap(PlannedStartTime.minute(from:))
        return state
    }
}
