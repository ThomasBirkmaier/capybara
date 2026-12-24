import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Revising a running block (issue #762): the strict validator and the all-or-nothing apply
/// against a real store. One running block from Monday 2026-11-23 (+01:00): W1 with bench on
/// Monday (trained, a logged set) and Wednesday and a ride on Friday, W2 with bench on Monday and
/// squat on Wednesday. Today is Tuesday 2026-11-24 unless a test says otherwise.
@Suite("InterchangeBlockRevision")
@MainActor
struct InterchangeBlockRevisionTests {

    static let calendar = InterchangeWeekPlanTests.calendar

    nonisolated static func date(_ day: Int, hour: Int = 0) -> Date {
        InterchangeWeekPlanTests.date(day, hour: hour)
    }

    struct Graph {
        let container: ModelContainer
        let profile: AthleteProfile
        let block: TrainingBlock
        let week1: TrainingCycle
        let week2: TrainingCycle
        let bench: Exercise
        let squat: Exercise
        let facePull: Exercise
        let trained: TrainingDay
        let wednesday: TrainingDay
        let ride: TrainingDay
        let nextMonday: TrainingDay
        let nextWednesday: TrainingDay
        var context: ModelContext { container.mainContext }

        func validate(
            _ plan: InterchangeBlockRevision, now: Date = InterchangeBlockRevisionTests.date(1),
            running: Set<UUID> = []
        ) throws -> InterchangeBlockRevisionValidation {
            let inputs = try InterchangeBlockRevisionImporter.inputs(for: profile, context: context)
            return InterchangeBlockRevisionValidator.validate(
                plan, state: inputs.state, library: inputs.library, runningDayIDs: running, now: now,
                calendar: InterchangeBlockRevisionTests.calendar
            )
        }

        func revision(
            _ days: [InterchangeBlockRevision.Day], newWeeks: [InterchangeBlockRevision.NewWeek]? = nil,
            newExercises: [InterchangePlan.NewExercise]? = nil
        ) -> InterchangeBlockRevision {
            InterchangeBlockRevision(
                format: InterchangePlan.formatIdentifier, formatVersion: InterchangePlan.currentFormatVersion,
                kind: InterchangeBlockRevision.kind, createdAt: nil, createdBy: "Claude", basedOnExportAt: nil,
                athleteId: nil, blockId: block.id, note: "Shoulder: no bench for two weeks.",
                newExercises: newExercises, rideTemplates: nil, exerciseAdjustments: nil, newWeeks: newWeeks,
                days: days
            )
        }

        func apply(
            _ validated: InterchangeValidatedBlockRevision, now: Date = InterchangeBlockRevisionTests.date(1)
        ) throws -> InterchangeBlockRevisionImporter.Applied {
            try InterchangeBlockRevisionImporter.apply(
                validated, profileID: profile.id, container: container, now: now,
                calendar: InterchangeBlockRevisionTests.calendar
            )
        }

        /// A fresh context's view of the day, after the importer saved in its own.
        func reloaded(_ id: UUID) throws -> TrainingDay? {
            try ModelContext(container).fetch(FetchDescriptor<TrainingDay>()).first { $0.id == id }
        }
    }

    func exercise(
        _ name: String, _ kind: ExerciseKind, profile: AthleteProfile, context: ModelContext
    ) -> Exercise {
        let exercise = Exercise()
        exercise.name = name
        exercise.kind = kind
        exercise.profile = profile
        context.insert(exercise)
        return exercise
    }

    func day(
        _ offset: Int, hour: Int = 18, sortOrder: Int, cycle: TrainingCycle, slots: [Exercise] = [],
        cycling: Bool = false, context: ModelContext
    ) -> TrainingDay {
        let day = TrainingDay()
        day.date = Self.date(offset, hour: hour)
        day.sortOrder = sortOrder
        day.cycle = cycle
        context.insert(day)
        if cycling {
            day.sessionType = .cycling
            day.rideTemplateId = "threshold-3x8"
        }
        for (index, exercise) in slots.enumerated() {
            let slot = PlannedExercise()
            slot.exercise = exercise
            slot.sortOrder = index
            slot.plannedSets = 3
            slot.plannedReps = 5
            slot.targetRPE = 8
            context.insert(slot)
            day.exercises.append(slot)
        }
        return day
    }

    func makeGraph() throws -> Graph {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        profile.name = "Lifter"
        context.insert(profile)
        let bench = exercise("Bench Press", .mainLift, profile: profile, context: context)
        let squat = exercise("Squat", .mainLift, profile: profile, context: context)
        let facePull = exercise("Face Pull", .accessory, profile: profile, context: context)
        let block = TrainingBlock()
        block.name = "Strength"
        block.startDate = Self.date(0)
        block.profile = profile
        block.plannedOneRepMaxes = [bench.id: 100, squat.id: 140]
        context.insert(block)
        let week1 = TrainingCycle()
        week1.name = "W1"
        week1.isRoot = true
        week1.block = block
        context.insert(week1)
        let week2 = TrainingCycle()
        week2.name = "W2"
        week2.sortOrder = 1
        week2.block = block
        context.insert(week2)
        let trained = day(0, sortOrder: 0, cycle: week1, slots: [bench], context: context)
        trained.status = .completed
        let set = LoggedSet()
        set.weight = 80
        set.reps = 5
        set.completedAt = Self.date(0, hour: 18)
        context.insert(set)
        trained.exercises.first?.loggedSets.append(set)
        let wednesday = day(2, sortOrder: 1, cycle: week1, slots: [bench], context: context)
        let ride = day(4, hour: 7, sortOrder: 2, cycle: week1, cycling: true, context: context)
        let nextMonday = day(7, sortOrder: 0, cycle: week2, slots: [bench], context: context)
        let nextWednesday = day(9, sortOrder: 1, cycle: week2, slots: [squat], context: context)
        context.saveChanges()
        return Graph(
            container: container, profile: profile, block: block, week1: week1, week2: week2, bench: bench,
            squat: squat, facePull: facePull, trained: trained, wednesday: wednesday, ride: ride,
            nextMonday: nextMonday, nextWednesday: nextWednesday
        )
    }

    func sets(
        _ reps: Int, _ rpe: Double, weight: Double? = nil, count: Int = 3
    ) -> [InterchangePlan.PlannedSet] {
        Array(
            repeating: InterchangePlan.PlannedSet(
                reps: reps, rpe: rpe, weight: weight, durationSeconds: nil, isAMRAP: nil
            ),
            count: count
        )
    }

    func slot(_ exercise: Exercise, _ sets: [InterchangePlan.PlannedSet]) -> InterchangePlan.Slot {
        InterchangePlan.Slot(exerciseId: exercise.id, newExerciseKey: nil, note: nil, sets: sets)
    }

    func change(
        _ day: TrainingDay, week: String? = nil, to offset: Int? = nil, note: String? = nil,
        exercises: [InterchangePlan.Slot]? = nil, remove: Bool? = nil
    ) -> InterchangeBlockRevision.Day {
        InterchangeBlockRevision.Day(
            dayId: day.id, checksum: InterchangeDayChecksum.checksum(of: day), week: week,
            date: offset.map { Self.date($0) }, note: note, sessionType: nil, exercises: exercises, cycling: nil,
            remove: remove
        )
    }

    func errorCodes(_ validation: InterchangeBlockRevisionValidation) -> [InterchangePlanIssue.Code] {
        guard case .invalid(let errors, _) = validation else { return [] }
        return errors.map(\.code)
    }

    func validated(
        _ validation: InterchangeBlockRevisionValidation
    ) throws -> InterchangeValidatedBlockRevision {
        guard case .valid(let revision) = validation else {
            Issue.record("Expected a valid revision, got \(validation)")
            throw CancellationError()
        }
        return revision
    }

    // MARK: - Start times (issue #942)

    private func timed(_ day: TrainingDay, to offset: Int? = nil, startTime: String?) -> InterchangeBlockRevision.Day {
        var entry = change(day, to: offset)
        entry.startTime = startTime
        return entry
    }

    @Test("Issue #942: a revision sets a start time on an open day that keeps its date, and on a new day")
    func sr_79b11e03_ak_yzxx_revisionSetsStartTime() throws {
        let graph = try makeGraph()
        var added = InterchangeBlockRevision.Day(
            dayId: nil, checksum: nil, week: graph.week2.id.uuidString, date: Self.date(11), note: nil,
            sessionType: nil, exercises: [slot(graph.squat, sets(5, 7))], cycling: nil, remove: nil
        )
        added.startTime = "09:00"
        let plan = graph.revision([timed(graph.wednesday, startTime: "07:15"), added])
        let revision = try validated(try graph.validate(plan))
        #expect(revision.operations.map(\.newStartMinute) == [435, 540])
        let diff = try #require(revision.diff)
        #expect(diff.weeks.flatMap(\.days).filter(\.startChanged).map(\.newStartMinute) == [435, 540])

        _ = try graph.apply(revision)
        let wednesday = try #require(try graph.reloaded(graph.wednesday.id))
        #expect(wednesday.plannedStartMinute == 435)
        #expect(wednesday.date == Self.date(2, hour: 18))
        let new = try #require(try ModelContext(graph.container).fetch(FetchDescriptor<TrainingDay>()).first {
            Self.calendar.isDate($0.date, inSameDayAs: Self.date(11))
        })
        #expect(new.plannedStartMinute == 540)
    }

    @Test("Issue #942: a revision without a startTime keeps a moved day's start time; an empty one removes it")
    func sr_79b11e03_ak_c5g1_sr_79b11e03_ak_s3zp_revisionKeepsOrClearsStartTime() throws {
        let graph = try makeGraph()
        graph.wednesday.plannedStartMinute = 600
        graph.nextMonday.plannedStartMinute = 660
        graph.context.saveChanges()
        let plan = graph.revision([
            timed(graph.wednesday, to: 3, startTime: nil),
            timed(graph.nextMonday, startTime: "")
        ])
        let revision = try validated(try graph.validate(plan))
        _ = try graph.apply(revision)
        let wednesday = try #require(try graph.reloaded(graph.wednesday.id))
        #expect(wednesday.date == Self.date(3, hour: 18))
        #expect(wednesday.plannedStartMinute == 600)
        #expect(try graph.reloaded(graph.nextMonday.id)?.plannedStartMinute == nil)
    }

    @Test("Issue #942: a startTime that is no time of day rejects the whole revision; remove takes none")
    func sr_79b11e03_ak_drgz_revisionInvalidStartTime() throws {
        let graph = try makeGraph()
        for text in ["24:00", "7:30", "18:5", "noon"] {
            let validation = try graph.validate(graph.revision([timed(graph.wednesday, startTime: text)]))
            #expect(errorCodes(validation).contains(.invalidStartTime), "\(text)")
        }
        var removed = change(graph.nextWednesday, remove: true)
        removed.startTime = "18:00"
        #expect(errorCodes(try graph.validate(graph.revision([removed]))).contains(.revisionRemoveWithChanges))
    }

    // MARK: - The injury case

    @Test("Bench out, a face pull and a new rehab exercise in: only the named days change, the trained one stays")
    func sr_41b96989_ak_wzmf_injuryRevisionApplies() throws {
        let graph = try makeGraph()
        let rehab = InterchangePlan.NewExercise(
            key: "er", name: "External Rotation", kind: .rehab, target: nil, load: nil, muscleShares: nil,
            categoryName: nil, oneRepMaxBaseExerciseId: nil, oneRepMaxBaseNewExerciseKey: nil, oneRepMaxFactor: nil
        )
        let rehabSlot = InterchangePlan.Slot(
            exerciseId: nil, newExerciseKey: "er", note: "Pain-free range", sets: sets(15, 6)
        )
        let plan = graph.revision([
            change(graph.wednesday, note: "Shoulder", exercises: [
                slot(graph.squat, sets(5, 7)), slot(graph.facePull, sets(15, 7, weight: 20))
            ]),
            change(graph.nextMonday, exercises: [rehabSlot, slot(graph.squat, sets(5, 7.5))])
        ], newExercises: [rehab])
        let revision = try validated(try graph.validate(plan))
        #expect(revision.operations.map(\.dayId) == [graph.wednesday.id, graph.nextMonday.id])
        #expect(revision.lockedDayCount == 1)
        #expect(!revision.extendsBlock)
        let diff = try #require(revision.diff)
        let wednesday = try #require(diff.weeks.first?.days.first)
        #expect(Set(wednesday.exercises.map(\.change)) == [.added, .removed])
        #expect(wednesday.exercises.first { $0.change == .removed }?.name == "Bench Press")

        let trainedChecksum = InterchangeDayChecksum.checksum(of: graph.trained)
        let applied = try graph.apply(revision)
        #expect(applied.blockID == graph.block.id)
        #expect(applied.removedCalendarEvents.isEmpty)

        let trained = try #require(try graph.reloaded(graph.trained.id))
        #expect(InterchangeDayChecksum.checksum(of: trained) == trainedChecksum)
        #expect(trained.exercises.flatMap(\.loggedSets).map(\.weight) == [80])
        let revised = try #require(try graph.reloaded(graph.wednesday.id))
        #expect(revised.sortedExercises.compactMap { $0.exercise?.name } == ["Squat", "Face Pull"])
        #expect(revised.note == "Shoulder")
        #expect(revised.date == Self.date(2, hour: 18))
        let next = try #require(try graph.reloaded(graph.nextMonday.id))
        #expect(next.sortedExercises.compactMap { $0.exercise?.name } == ["External Rotation", "Squat"])
        #expect(next.sortedExercises.first?.note == "Pain-free range")
        let untouched = try #require(try graph.reloaded(graph.nextWednesday.id))
        #expect(untouched.sortedExercises.compactMap { $0.exercise?.name } == ["Squat"])
        let blocks = try ModelContext(graph.container).fetch(FetchDescriptor<TrainingBlock>())
        #expect(blocks.first?.plannedOneRepMaxes == [graph.bench.id: 100, graph.squat.id: 140])
    }

    @Test("A revision of a scheduled and of a draft block passes and leaves the block scheduled or a draft (#1140)")
    func sr_41b96989_ak_z6dk_revisionOfScheduledAndDraftBlock() throws {
        for isDraft in [false, true] {
            let graph = try makeGraph()
            // Nothing trained yet, and today lies before the block's first day.
            graph.trained.status = .planned
            let logged = graph.trained.exercises.flatMap(\.loggedSets)
            for planned in graph.trained.exercises { planned.loggedSets.removeAll() }
            for set in logged { graph.context.delete(set) }
            graph.block.isPlanningFinished = !isDraft
            graph.context.saveChanges()
            let now = Self.date(-3)
            let plan = graph.revision([
                change(graph.wednesday, note: "Later", exercises: [slot(graph.squat, sets(5, 7))])
            ])
            let revision = try validated(try graph.validate(plan, now: now))
            #expect(revision.operations.map(\.dayId) == [graph.wednesday.id])
            let diff = try #require(revision.diff)
            #expect(!diff.weeks.isEmpty)
            let applied = try graph.apply(revision, now: now)
            #expect(applied.blockID == graph.block.id)
            let revised = try #require(try graph.reloaded(graph.wednesday.id))
            #expect(revised.note == "Later")
            #expect(revised.sortedExercises.compactMap { $0.exercise?.name } == ["Squat"])
            let blocks = try ModelContext(graph.container).fetch(FetchDescriptor<TrainingBlock>())
            #expect(blocks.first?.isPlanningFinished == !isDraft)
        }
    }

    // MARK: - What stays locked

    @Test("Trained, past, running and changed days reject the whole revision")
    func sr_41b96989_ak_fy0r_lockedDays() throws {
        let graph = try makeGraph()
        let wednesday = [slot(graph.squat, sets(5, 7))]
        #expect(errorCodes(try graph.validate(graph.revision([change(graph.trained, exercises: wednesday)])))
            == [.weekDayLocked])
        #expect(errorCodes(try graph.validate(
            graph.revision([change(graph.wednesday, exercises: wednesday)]), now: Self.date(3)
        )) == [.revisionDayInPast])
        #expect(errorCodes(try graph.validate(
            graph.revision([change(graph.wednesday, exercises: wednesday)]), running: [graph.wednesday.id]
        )) == [.revisionSessionRunning])

        var stale = change(graph.wednesday, exercises: wednesday)
        stale.checksum = "0000000000000000"
        #expect(errorCodes(try graph.validate(graph.revision([stale]))) == [.weekDayChanged])
        stale.checksum = nil
        #expect(errorCodes(try graph.validate(graph.revision([stale]))) == [.weekDayChanged])

        graph.wednesday.status = .skipped
        #expect(errorCodes(try graph.validate(graph.revision([change(graph.wednesday, exercises: wednesday)])))
            .contains(.weekDayLocked))
    }

    @Test("A day trained between the preview and Apply rejects it, and nothing is written")
    func sr_41b96989_ak_fy0r_applyRechecks() throws {
        let graph = try makeGraph()
        let revision = try validated(try graph.validate(graph.revision([
            change(graph.wednesday, exercises: [slot(graph.squat, sets(5, 7))]),
            change(graph.nextMonday, remove: true)
        ])))
        graph.wednesday.status = .completed
        graph.context.saveChanges()
        #expect(throws: InterchangeBlockRevisionImporter.ImportError.self) { try graph.apply(revision) }
        #expect(try graph.reloaded(graph.nextMonday.id) != nil)
        let wednesday = try #require(try graph.reloaded(graph.wednesday.id))
        #expect(wednesday.sortedExercises.compactMap { $0.exercise?.name } == ["Bench Press"])
    }

    // MARK: - Shape of the block

    @Test("A repeated week: days move into an appended week, the block gets longer and says so")
    func sr_41b96989_ak_g1q8_extendsBlock() throws {
        let graph = try makeGraph()
        let plan = graph.revision(
            [
                change(graph.nextMonday, week: "W3", to: 14),
                change(graph.nextWednesday, week: "W3", to: 16),
                InterchangeBlockRevision.Day(
                    week: graph.week2.id.uuidString, date: Self.date(7),
                    exercises: [slot(graph.squat, sets(5, 6.5))]
                )
            ],
            newWeeks: [InterchangeBlockRevision.NewWeek(key: "W3", name: nil, deload: nil, rideScalePercent: nil)]
        )
        let validation = try graph.validate(plan)
        let revision = try validated(validation)
        #expect(revision.newWeekNames == ["W3"])
        #expect(revision.warnings.map(\.code).contains(.revisionExtendsBlock))
        #expect(revision.diff?.weeks.last?.days.first?.movesDate == true)

        _ = try graph.apply(revision)
        let block = try #require(try ModelContext(graph.container).fetch(FetchDescriptor<TrainingBlock>()).first)
        #expect(block.sortedCycles.map(\.name) == ["W1", "W2", "W3"])
        #expect(block.sortedCycles[2].sortedDays.map(\.id) == [graph.nextMonday.id, graph.nextWednesday.id])
        #expect(block.sortedCycles[2].sortedDays.first?.date == Self.date(14, hour: 18))
        #expect(block.sortedCycles[1].sortedDays.count == 1)
    }

    @Test("Moving into the next block, breaking the week order or leaving a new week empty is refused")
    func sr_41b96989_ak_g1q8_shapeRules() throws {
        let graph = try makeGraph()
        let next = TrainingBlock()
        next.name = "Peak"
        next.profile = graph.profile
        next.startDate = Self.date(14)
        graph.context.insert(next)
        let nextWeek = TrainingCycle()
        nextWeek.block = next
        graph.context.insert(nextWeek)
        _ = day(14, sortOrder: 0, cycle: nextWeek, slots: [graph.squat], context: graph.context)
        graph.context.saveChanges()
        let newWeek = [InterchangeBlockRevision.NewWeek(key: "W3", name: nil, deload: nil, rideScalePercent: nil)]

        let intoNextBlock = graph.revision([change(graph.nextWednesday, week: "W3", to: 14)], newWeeks: newWeek)
        #expect(errorCodes(try graph.validate(intoNextBlock)).contains(.revisionOverlapsBlock))
        #expect(errorCodes(try graph.validate(graph.revision([change(graph.wednesday, to: 8)])))
            .contains(.datesNotAscending))
        #expect(errorCodes(try graph.validate(graph.revision([change(graph.wednesday, note: "x")], newWeeks: newWeek)))
            .contains(.emptyWeek))
        #expect(errorCodes(try graph.validate(graph.revision([change(graph.nextWednesday, week: "W9")])))
            == [.revisionUnknownWeek])
    }

    @Test("A revision that only adds a day can't be imported twice")
    func sr_41b96989_ak_q6k3_addedDayOnlyOnce() throws {
        let graph = try makeGraph()
        let plan = graph.revision([
            InterchangeBlockRevision.Day(
                week: graph.week2.id.uuidString, date: Self.date(11), exercises: [slot(graph.squat, sets(5, 7))]
            )
        ])
        let first = try validated(try graph.validate(plan))
        _ = try graph.apply(first)

        let again = try graph.validate(plan)
        #expect(errorCodes(again) == [.revisionNewDayExists])

        // Another exercise on the same day is a new session, not the same one again.
        let other = graph.revision([
            InterchangeBlockRevision.Day(
                week: graph.week2.id.uuidString, date: Self.date(11), exercises: [slot(graph.bench, sets(5, 7))]
            )
        ])
        #expect(!errorCodes(try graph.validate(other)).contains(.revisionNewDayExists))
    }

    @Test("A day moved or added more than two years ahead is refused")
    func sr_41b96989_ak_qnk1_notTooFarAhead() throws {
        let graph = try makeGraph()
        let newWeek = [InterchangeBlockRevision.NewWeek(key: "W3", name: nil, deload: nil, rideScalePercent: nil)]
        let moved = graph.revision([change(graph.nextWednesday, week: "W3", to: 3 * 365)], newWeeks: newWeek)
        #expect(errorCodes(try graph.validate(moved)).contains(.dateOutOfRange))
        let added = graph.revision([
            InterchangeBlockRevision.Day(
                week: graph.week2.id.uuidString, date: Self.date(3 * 365),
                exercises: [slot(graph.squat, sets(5, 6.5))]
            )
        ])
        #expect(errorCodes(try graph.validate(added)).contains(.dateOutOfRange))
        // Within two years nothing about the date is refused.
        let near = graph.revision([change(graph.nextWednesday, week: "W3", to: 400)], newWeeks: newWeek)
        #expect(!errorCodes(try graph.validate(near)).contains(.dateOutOfRange))
    }

    @Test("Removing the last open days ends the block and hands back their calendar events")
    func sr_41b96989_ak_b13g_removeDays() throws {
        let graph = try makeGraph()
        graph.nextMonday.calendarEventIdentifier = "event-1"
        graph.context.saveChanges()
        let plan = graph.revision([graph.wednesday, graph.ride, graph.nextMonday, graph.nextWednesday].map {
            change($0, remove: true)
        })
        let revision = try validated(try graph.validate(plan))
        #expect(revision.endsBlock)
        #expect(revision.warnings.map(\.code).contains(.revisionEndsBlock))
        let applied = try graph.apply(revision)
        #expect(applied.removedCalendarEvents == ["event-1"])
        let days = try ModelContext(graph.container).fetch(FetchDescriptor<TrainingDay>())
        #expect(days.map(\.id) == [graph.trained.id])
        #expect(try ModelContext(graph.container).fetch(FetchDescriptor<LoggedSet>()).count == 1)
    }

    // MARK: - Content rules

    @Test("A day keeps its kind, a removed day carries nothing else, and an empty entry only warns")
    func sr_41b96989_ak_mjyn_entryRules() throws {
        let graph = try makeGraph()
        var toRide = change(graph.wednesday)
        toRide.cycling = InterchangeCyclingSession(name: "", segments: [], templateId: "threshold-3x8")
        #expect(errorCodes(try graph.validate(graph.revision([toRide]))) == [.revisionKindChange])
        let rideToStrength = change(graph.ride, exercises: [slot(graph.squat, sets(5, 7))])
        #expect(errorCodes(try graph.validate(graph.revision([rideToStrength]))) == [.revisionKindChange])
        #expect(errorCodes(try graph.validate(graph.revision([change(graph.wednesday, to: 3, remove: true)])))
            == [.revisionRemoveWithChanges])
        let nothing = try graph.validate(
            graph.revision([change(graph.wednesday), change(graph.nextMonday, note: "Easy")])
        )
        #expect(try validated(nothing).warnings.map(\.code).contains(.revisionChangesNothing))
        #expect(errorCodes(try graph.validate(graph.revision([InterchangeBlockRevision.Day(date: Self.date(5))])))
            == [.revisionNewDayIncomplete])
        #expect(errorCodes(try graph.validate(graph.revision([]))) == [.revisionEmpty])
    }

    @Test("New content passes the block plan's rules; a lift without any 1RM can't be planned")
    func sr_41b96989_ak_mjyn_contentRules() throws {
        let graph = try makeGraph()
        #expect(errorCodes(try graph.validate(graph.revision([
            change(graph.wednesday, exercises: [slot(graph.facePull, sets(15, 7))])
        ]))) == [.weightMissing, .weightMissing, .weightMissing])
        #expect(errorCodes(try graph.validate(graph.revision([
            change(graph.wednesday, exercises: [slot(graph.bench, sets(5, 7, weight: 60, count: 1))])
        ]))) == [.weightNotAllowed])

        let deadlift = exercise("Deadlift", .mainLift, profile: graph.profile, context: graph.context)
        graph.context.saveChanges()
        #expect(errorCodes(try graph.validate(graph.revision([
            change(graph.wednesday, exercises: [slot(deadlift, sets(5, 7))])
        ]))) == [.missingOneRepMax])
    }

    @Test("A coached athlete's revision holds no ride; a closed block is no target")
    func sr_41b96989_ak_mjyn_coachedAndClosed() throws {
        let graph = try makeGraph()
        graph.profile.isCoachedAthlete = true
        graph.context.saveChanges()
        var ride = change(graph.ride)
        ride.cycling = InterchangeCyclingSession(name: "", segments: [], templateId: "threshold-3x8", scalePercent: -5)
        var plan = graph.revision([ride])
        plan.athleteId = graph.profile.id
        #expect(errorCodes(try graph.validate(plan)).contains(.coachedAthleteRide))

        graph.profile.isCoachedAthlete = false
        graph.block.isClosed = true
        graph.context.saveChanges()
        #expect(errorCodes(try graph.validate(graph.revision([change(graph.wednesday, note: "x")])))
            .contains(.weekBlockClosed))
    }

    // MARK: - File

    @Test("A file with kind \"revision\" is detected and decoded")
    func sr_41b96989_ak_mjyn_fileDecoding() throws {
        let graph = try makeGraph()
        let checksum = InterchangeDayChecksum.checksum(of: graph.wednesday)
        let json = """
            {"format":"capybara.plan","formatVersion":1,"kind":"revision","blockId":"\(graph.block.id.uuidString)",
             "days":[{"dayId":"\(graph.wednesday.id.uuidString)","checksum":"\(checksum)","date":"2026-11-26",
                      "exercises":[{"exerciseId":"\(graph.squat.id.uuidString)","sets":[{"reps":5,"rpe":7}]}]}]}
            """
        let data = Data(json.utf8)
        #expect(InterchangePlanKind.detect(data) == .revision)
        let inputs = try InterchangeBlockRevisionImporter.inputs(for: graph.profile, context: graph.context)
        let validation = InterchangeBlockRevisionValidator.validate(
            data: data, state: inputs.state, library: inputs.library, now: Self.date(1), calendar: Self.calendar
        )
        let revision = try validated(validation)
        #expect(revision.operations.first?.newDate == Self.date(3, hour: 18))
        #expect(revision.operations.first?.movesDate == true)
    }
}
