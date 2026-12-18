import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The training log of a hand-filled weekly sheet (issue #589): the sheet code, the strict
/// validator and the all-or-nothing import into open days of a running week. One block, week W1
/// from Monday 2026-11-23 (+01:00): Squat and Pull-Up on Monday 18:00, Squat on Wednesday 18:00,
/// a ride on Friday 07:00 and Squat on Saturday 10:00. "Now" is Thursday 2026-11-26, noon.
@Suite("InterchangeTrainingLog")
@MainActor
struct InterchangeTrainingLogTests {

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3_600) ?? .gmt
        return calendar
    }()

    /// Monday 2026-11-23 00:00 (+01:00) plus `day` days and `hour` hours.
    nonisolated static func date(_ day: Int, hour: Int = 0) -> Date {
        Date(timeIntervalSince1970: 1_795_388_400 + TimeInterval(day * 86_400 + hour * 3_600))
    }

    nonisolated static let now = date(3, hour: 12)

    private struct Graph {
        let container: ModelContainer
        let profile: AthleteProfile
        let block: TrainingBlock
        let week: TrainingCycle
        let squat: Exercise
        let pullUp: Exercise
        let plank: Exercise
        let monday: TrainingDay
        let wednesday: TrainingDay
        let ride: TrainingDay
        let saturday: TrainingDay
        var context: ModelContext { container.mainContext }

        func validate(
            _ log: InterchangeTrainingLog, now: Date = InterchangeTrainingLogTests.now
        ) throws -> InterchangeTrainingLogValidation {
            let (state, library) = try InterchangeTrainingLogImporter.inputs(for: profile, context: context)
            return InterchangeTrainingLogValidator.validate(
                log, state: state, library: library, now: now, calendar: InterchangeTrainingLogTests.calendar
            )
        }

        func apply(_ validated: InterchangeValidatedTrainingLog) throws {
            try InterchangeTrainingLogImporter.apply(
                validated, profileID: profile.id, container: container,
                now: InterchangeTrainingLogTests.now, calendar: InterchangeTrainingLogTests.calendar
            )
        }

        func log(_ days: [InterchangeTrainingLog.Day], sheetCode: String? = nil) -> InterchangeTrainingLog {
            InterchangeTrainingLog(
                format: InterchangePlan.formatIdentifier, formatVersion: InterchangePlan.currentFormatVersion,
                kind: InterchangeTrainingLog.kind, createdAt: nil, createdBy: "Claude", athleteId: nil,
                source: "Scan W1.pdf", sheetCode: sheetCode, blockId: block.id, weekId: week.id, note: nil,
                days: days
            )
        }

        /// A fresh copy of `day` from the store, as another context saved it.
        func reloaded(_ day: TrainingDay) throws -> TrainingDay {
            let id = day.id
            let context = ModelContext(container)
            return try #require(try context.fetch(FetchDescriptor<TrainingDay>()).first { $0.id == id })
        }
    }

    private func makeGraph() throws -> Graph {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        profile.name = "Lifter"
        context.insert(profile)
        func add(_ name: String, kind: ExerciseKind, target: SetTarget, load: SetLoad) -> Exercise {
            let exercise = Exercise()
            exercise.name = name
            exercise.kind = kind
            exercise.target = target
            exercise.load = load
            exercise.profile = profile
            context.insert(exercise)
            return exercise
        }
        let squat = add("Squat", kind: .mainLift, target: .reps, load: .loaded)
        let pullUp = add("Pull-Up", kind: .accessory, target: .reps, load: .bodyweightPlus)
        let plank = add("Plank", kind: .accessory, target: .time, load: .bodyweight)
        let block = TrainingBlock()
        block.name = "Hypertrophy"
        block.startDate = Self.date(0)
        block.profile = profile
        context.insert(block)
        let week = TrainingCycle()
        week.name = "W1"
        week.isRoot = true
        week.block = block
        context.insert(week)
        func day(_ offset: Int, hour: Int, sortOrder: Int, exercises: [Exercise], cycling: Bool = false) -> TrainingDay {
            let day = TrainingDay()
            day.date = Self.date(offset, hour: hour)
            day.sortOrder = sortOrder
            if cycling {
                day.sessionType = .cycling
                day.rideTemplateId = "threshold-3x8"
            }
            day.cycle = week
            context.insert(day)
            for (index, exercise) in exercises.enumerated() {
                let planned = PlannedExercise()
                planned.exercise = exercise
                planned.sortOrder = index
                planned.day = day
                context.insert(planned)
            }
            return day
        }
        let monday = day(0, hour: 18, sortOrder: 0, exercises: [squat, pullUp])
        let wednesday = day(2, hour: 18, sortOrder: 1, exercises: [squat])
        let ride = day(4, hour: 7, sortOrder: 2, exercises: [], cycling: true)
        let saturday = day(5, hour: 10, sortOrder: 3, exercises: [squat])
        try context.save()
        return Graph(
            container: container, profile: profile, block: block, week: week, squat: squat, pullUp: pullUp,
            plank: plank, monday: monday, wednesday: wednesday, ride: ride, saturday: saturday
        )
    }

    private func codes(_ validation: InterchangeTrainingLogValidation) -> [InterchangePlanIssue.Code] {
        validation.errors.map(\.code)
    }

    private func mondayEntry(_ graph: Graph, date: Date? = nil) -> InterchangeTrainingLog.Day {
        InterchangeTrainingLog.Day(
            dayId: graph.monday.id, date: date, note: "Knee fine",
            exercises: [
                InterchangeTrainingLog.Slot(exerciseId: graph.squat.id, sets: [
                    .init(reps: 5, weight: 140, rpe: 7),
                    .init(reps: 5, weight: 145, rpe: 8, uncertain: ["weight"]),
                    .init(reps: 4, weight: 145)
                ]),
                InterchangeTrainingLog.Slot(exerciseId: graph.pullUp.id, sets: [.init(reps: 8, weight: 10, rpe: 8)]),
                InterchangeTrainingLog.Slot(exerciseId: graph.plank.id, sets: [.init(durationSeconds: 60)])
            ]
        )
    }

    // MARK: - Sheet code

    @Test("The sheet code names athlete, block and week, and reads back tolerantly")
    func sr_81b42f66_ak_n8p4_sheetCode() throws {
        let profile = try #require(UUID(uuidString: "7F3C1111-0000-4000-8000-000000000001"))
        let block = try #require(UUID(uuidString: "B10C0A22-0000-4000-8000-000000000001"))
        let code = InterchangeSheetCode(profileID: profile, blockID: block, weekNumber: 2)
        #expect(code.text == "7F3C-B10C0A-W2")
        #expect(InterchangeSheetCode.parse("7f3c · b10c0a · w2") == code)
        #expect(InterchangeSheetCode.parse("Capybara 7F3C-B10C0A-W2") == code)
        #expect(InterchangeSheetCode.parse("7F3C-B10C0A-W2")?.matches(profileID: profile, blockID: block, weekNumber: 2) == true)
        #expect(code.matches(profileID: profile, blockID: block, weekNumber: 3) == false)
        #expect(InterchangeSheetCode.parse("7F3C-B10C0A") == nil)
        #expect(InterchangeSheetCode.parse("7F3C-B10CXX-W2") == nil)
        #expect(InterchangeSheetCode.parse("7F3C-B10C0A-W0") == nil)
    }

    @Test("A sheet printed before its week's strength days changed is refused; an old code without check reads")
    func sr_81b42f66_ak_pzp0_sheetPrintedBeforeAChange() throws {
        let graph = try makeGraph()
        // The check is two hex digits, so random ids would collide for one run in 256. These
        // fixed ids give "95" for the printed order and "EF" once Saturday moves first.
        func fixed(_ suffix: String) throws -> UUID {
            try #require(UUID(uuidString: "00000000-0000-0000-0000-0000000000" + suffix))
        }
        graph.week.id = try fixed("A1")
        graph.monday.id = try fixed("D1")
        graph.wednesday.id = try fixed("D3")
        graph.saturday.id = try fixed("D6")
        try graph.context.save()
        let printed = InterchangeSheetCode(
            profileID: graph.profile.id, blockID: graph.block.id, weekNumber: 1, weekID: graph.week.id,
            strengthDayIDs: [graph.monday.id, graph.wednesday.id, graph.saturday.id]
        )
        #expect(printed.text.split(separator: "-").count == 4)
        #expect(InterchangeSheetCode.parse(printed.text) == printed)
        let entry = mondayEntry(graph)
        #expect(try graph.validate(graph.log([entry], sheetCode: printed.text)).errors.isEmpty)

        // A strength day moved before Monday: "Day 1" on the sheet now means another session.
        // (A revision renumbers the days by date, as here.)
        graph.saturday.date = Self.date(-1, hour: 10)
        graph.saturday.sortOrder = -1
        try graph.context.save()
        let changed = try graph.validate(graph.log([entry], sheetCode: printed.text))
        #expect(codes(changed) == [.logSheetCodeMismatch])

        let old = InterchangeSheetCode(profileID: graph.profile.id, blockID: graph.block.id, weekNumber: 1)
        #expect(try graph.validate(graph.log([entry], sheetCode: old.text)).errors.isEmpty)
    }

    // MARK: - Validation and import

    @Test("A valid log fills Monday, skips Wednesday, adds the extra exercise and appends the note")
    func sr_81b42f66_ak_pdwx_validLogImports() throws {
        let graph = try makeGraph()
        graph.monday.note = "Heavy day"
        try graph.context.save()
        let code = InterchangeSheetCode(profileID: graph.profile.id, blockID: graph.block.id, weekNumber: 1).text
        let log = graph.log([
            mondayEntry(graph),
            InterchangeTrainingLog.Day(dayId: graph.wednesday.id, skipped: true)
        ], sheetCode: code)
        let validation = try graph.validate(log)
        #expect(validation.errors.isEmpty)
        let validated = try #require(validation.validatedLog)
        #expect(validated.setCount == 5)
        #expect(validated.uncertainSetCount == 1)
        #expect(validated.warnings.map(\.code).contains(.logUncertainValues))
        #expect(validated.warnings.map(\.code).contains(.historySetsWithoutRPE))
        let monday = try #require(validated.days.first)
        #expect(monday.exercises.map(\.isExtra) == [false, false, true])

        try graph.apply(validated)

        let loggedMonday = try graph.reloaded(graph.monday)
        #expect(loggedMonday.status == .completed)
        #expect(loggedMonday.note == "Heavy day\nKnee fine")
        #expect(loggedMonday.date == Self.date(0, hour: 18))
        let exercises = loggedMonday.sortedExercises
        #expect(exercises.map { $0.exercise?.name } == ["Squat", "Pull-Up", "Plank"])
        let squatSets = exercises[0].sortedLoggedSets
        #expect(squatSets.map(\.weight) == [140, 145, 145])
        #expect(squatSets.map(\.reps) == [5, 5, 4])
        #expect(squatSets.map(\.rpe) == [7, 8, nil])
        #expect(squatSets.first?.completedAt == Self.date(0, hour: 12))
        #expect(squatSets.last?.completedAt == Self.date(0, hour: 12).addingTimeInterval(120))
        #expect(exercises[1].sortedLoggedSets.first?.weight == 10)
        #expect(exercises[2].sortedLoggedSets.first?.durationSeconds == 60)
        #expect(exercises[2].sortedLoggedSets.first?.reps == 0)
        #expect(try graph.reloaded(graph.wednesday).status == .skipped)
        #expect(try graph.reloaded(graph.saturday).status == .planned)
        // Issue #692: the days the main context held before the import show the sheet too.
        #expect(graph.monday.status == .completed)
        #expect(graph.monday.note == "Heavy day\nKnee fine")
        #expect(graph.monday.sortedExercises.map { $0.exercise?.name } == ["Squat", "Pull-Up", "Plank"])
        #expect(graph.monday.sortedExercises.first?.sortedLoggedSets.map(\.weight) == [140, 145, 145])
        #expect(graph.wednesday.status == .skipped)
    }

    @Test("Trained on another day: the day moves there and keeps its time; outside the week is a warning")
    func sr_81b42f66_ak_q9ym_movedDate() throws {
        let graph = try makeGraph()
        let validation = try graph.validate(graph.log([mondayEntry(graph, date: Self.date(1, hour: 12))]))
        let validated = try #require(validation.validatedLog)
        #expect(validated.days.first?.movesDate == true)
        #expect(!validated.warnings.map(\.code).contains(.logDateOutsideWeek))
        try graph.apply(validated)
        #expect(try graph.reloaded(graph.monday).date == Self.date(1, hour: 18))

        let other = try makeGraph()
        let early = try other.validate(other.log([mondayEntry(other, date: Self.date(-1, hour: 12))]))
        #expect(early.errors.isEmpty)
        #expect(early.validatedLog?.warnings.map(\.code).contains(.logDateOutsideWeek) == true)
    }

    @Test("A training date more than four weeks from the planned day, or before 1990, is refused")
    func sr_81b42f66_ak_x8j7_dateFarFromPlanIsRefused() throws {
        let graph = try makeGraph()
        let wrongYear = try graph.validate(graph.log([mondayEntry(graph, date: Self.date(-29, hour: 12))]))
        #expect(wrongYear.errors.map(\.code) == [.logDateFarFromPlan])

        let ancient = try graph.validate(graph.log([mondayEntry(graph, date: Date(timeIntervalSince1970: 0))]))
        #expect(ancient.errors.map(\.code).contains(.logDateFarFromPlan))

        let fourWeeks = try graph.validate(graph.log([mondayEntry(graph, date: Self.date(-28, hour: 12))]))
        #expect(fourWeeks.errors.isEmpty)
        #expect(fourWeeks.validatedLog?.warnings.map(\.code).contains(.logDateOutsideWeek) == true)
    }

    @Test("Pre-created empty rows are replaced by the written sets")
    func sr_81b42f66_ak_pdwx_replacesEmptyRows() throws {
        let graph = try makeGraph()
        let squatSlot = try #require(graph.monday.sortedExercises.first)
        for index in 0..<3 {
            let row = LoggedSet()
            row.setIndex = index
            row.reps = 5
            row.exercise = squatSlot
            graph.context.insert(row)
        }
        try graph.context.save()
        let validated = try #require(try graph.validate(graph.log([mondayEntry(graph)])).validatedLog)
        try graph.apply(validated)
        let sets = try graph.reloaded(graph.monday).sortedExercises[0].sortedLoggedSets
        #expect(sets.count == 3)
        #expect(sets.allSatisfy { $0.completedAt != nil && $0.weight > 0 })
    }

    @Test("A day with training in the app, a future day, a ride and unknown references are rejected")
    func sr_81b42f66_ak_jrfh_rejections() throws {
        let graph = try makeGraph()
        let squatSlot = try #require(graph.wednesday.sortedExercises.first)
        let logged = LoggedSet()
        logged.reps = 5
        logged.weight = 100
        logged.completedAt = Self.date(2, hour: 18)
        logged.exercise = squatSlot
        graph.context.insert(logged)
        try graph.context.save()
        let squat = graph.squat.id
        func one(_ day: TrainingDay, date: Date? = nil) -> InterchangeTrainingLog.Day {
            InterchangeTrainingLog.Day(
                dayId: day.id, date: date,
                exercises: [InterchangeTrainingLog.Slot(exerciseId: squat, sets: [.init(reps: 5, weight: 100)])]
            )
        }
        #expect(codes(try graph.validate(graph.log([one(graph.wednesday)]))) == [.logDayNotOpen])
        #expect(codes(try graph.validate(graph.log([one(graph.saturday)]))) == [.logDayInFuture])
        #expect(codes(try graph.validate(graph.log([one(graph.saturday, date: Self.date(3))]))).isEmpty)
        #expect(codes(try graph.validate(graph.log([one(graph.ride, date: Self.date(3))]))) == [.logRideDay])
        #expect(codes(try graph.validate(graph.log([one(graph.monday), one(graph.monday)]))) == [.weekDuplicateDay])
        #expect(codes(try graph.validate(graph.log([]))) == [.emptyWeek])

        var unknownDay = one(graph.monday)
        unknownDay.dayId = UUID()
        #expect(codes(try graph.validate(graph.log([unknownDay]))) == [.weekUnknownDay])
        var unknownExercise = one(graph.monday)
        unknownExercise.exercises?[0].exerciseId = UUID()
        #expect(codes(try graph.validate(graph.log([unknownExercise]))) == [.unknownExercise])
        var noWeight = one(graph.monday)
        noWeight.exercises?[0].sets = [.init(reps: 5)]
        #expect(codes(try graph.validate(graph.log([noWeight]))) == [.weightMissing])
        let skippedWithSets = InterchangeTrainingLog.Day(
            dayId: graph.monday.id, skipped: true, exercises: one(graph.monday).exercises
        )
        #expect(codes(try graph.validate(graph.log([skippedWithSets]))) == [.historySkippedWithExercises])
        #expect(codes(try graph.validate(graph.log([InterchangeTrainingLog.Day(dayId: graph.monday.id)])))
            == [.historyDayEmpty])

        var wrongBlock = graph.log([one(graph.monday)])
        wrongBlock.blockId = UUID()
        #expect(codes(try graph.validate(wrongBlock)) == [.weekUnknownBlock])
        let wrongWeekCode = InterchangeSheetCode(profileID: graph.profile.id, blockID: graph.block.id, weekNumber: 2)
        #expect(codes(try graph.validate(graph.log([one(graph.monday)], sheetCode: wrongWeekCode.text)))
            == [.logSheetCodeMismatch])
        #expect(codes(try graph.validate(graph.log([one(graph.monday)], sheetCode: "smudged")))
            == [.logSheetCodeMismatch])
    }

    @Test("A day started or logged between the preview and the import rejects the log; nothing is written")
    func sr_81b42f66_ak_jrfh_applyRechecks() throws {
        let graph = try makeGraph()
        let validated = try #require(try graph.validate(graph.log([
            mondayEntry(graph), InterchangeTrainingLog.Day(dayId: graph.wednesday.id, skipped: true)
        ])).validatedLog)
        graph.wednesday.startedAt = Self.date(2, hour: 18)
        try graph.context.save()
        #expect(throws: InterchangeTrainingLogImporter.ImportError.self) { try graph.apply(validated) }
        let monday = try graph.reloaded(graph.monday)
        #expect(monday.status == .planned)
        #expect(monday.exercises.flatMap(\.loggedSets).isEmpty)
        #expect(monday.exercises.count == 2)
    }

    @Test("A strong main-lift set offers its new 1RM, once per lift and the highest")
    func sr_81b42f66_ak_c07s_recordCandidates() throws {
        let graph = try makeGraph()
        OneRepMax.record(
            150, for: graph.squat.id, profile: graph.profile, snapshots: [], context: graph.context,
            at: Self.date(-30), calendar: Self.calendar, now: Self.date(-30)
        )
        try graph.context.save()
        let validated = try #require(try graph.validate(graph.log([InterchangeTrainingLog.Day(
            dayId: graph.monday.id,
            exercises: [InterchangeTrainingLog.Slot(exerciseId: graph.squat.id, sets: [
                .init(reps: 3, weight: 145, rpe: 8), .init(reps: 3, weight: 150, rpe: 8), .init(reps: 3, weight: 150)
            ])]
        )])).validatedLog)
        let offers = InterchangeTrainingLogImporter.recordCandidates(
            validated, profile: graph.profile, context: graph.context, increment: 2.5, now: Self.now
        )
        #expect(offers.count == 1)
        #expect(offers.first?.sourceWeight == 150)
        #expect((offers.first?.newValue ?? 0) > 150)
        // Review N3: the record is dated to the sheet's day, not to the day of the import.
        #expect(offers.first?.sourceDate == Self.date(0, hour: 18))
    }

    @Test("Issue #704: a sheet's set within the spread of the running estimate is no record offer")
    func sr_81b42f66_ak_c07s_recordCandidatesNeedAnOutlier() throws {
        let graph = try makeGraph()
        OneRepMax.record(
            140, for: graph.squat.id, profile: graph.profile, snapshots: [], context: graph.context,
            at: Self.date(-30), calendar: Self.calendar, now: Self.date(-30)
        )
        // Three sessions before the sheet's week read as about 145 kg (125 × 3 @ 8).
        for offset in [-9, -5, -2] {
            let day = TrainingDay()
            day.date = Self.date(offset, hour: 12)
            day.status = .completed
            day.cycle = graph.week
            graph.context.insert(day)
            let slot = PlannedExercise()
            slot.exercise = graph.squat
            slot.day = day
            graph.context.insert(slot)
            let set = LoggedSet()
            set.weight = 125
            set.reps = 3
            set.rpe = 8
            set.completedAt = day.date
            set.exercise = slot
            graph.context.insert(set)
        }
        try graph.context.save()
        func offers(_ weight: Double) throws -> [SessionLogStore.OneRepMaxPR] {
            let validated = try #require(try graph.validate(graph.log([InterchangeTrainingLog.Day(
                dayId: graph.monday.id,
                exercises: [InterchangeTrainingLog.Slot(exerciseId: graph.squat.id, sets: [
                    .init(reps: 3, weight: weight, rpe: 8)
                ])]
            )])).validatedLog)
            return InterchangeTrainingLogImporter.recordCandidates(
                validated, profile: graph.profile, context: graph.context, increment: 2.5, now: Self.now
            )
        }
        // 127.5 × 3 @ 8 reads as 148 kg: above the tracked 140, inside the estimate's spread.
        #expect(try offers(127.5).isEmpty)
        // 135 × 3 @ 8 reads as 156 kg: above the spread.
        #expect(try offers(135).count == 1)
    }

    @Test("Review N3: an adopted sheet record is dated to its set's day and still holds today")
    func sr_81b42f66_ak_c07s_adoptedRecordDate() throws {
        let graph = try makeGraph()
        OneRepMax.record(
            140, for: graph.squat.id, profile: graph.profile, snapshots: [], context: graph.context,
            at: Self.date(-30), calendar: Self.calendar, now: Self.date(-30)
        )
        try graph.context.save()
        // A 1RM of its own on Tuesday, after the sheet's Monday.
        OneRepMax.record(
            145, for: graph.squat.id, profile: graph.profile,
            snapshots: try graph.context.fetch(FetchDescriptor<StrengthSnapshot>()), context: graph.context,
            at: Self.date(1, hour: 12), calendar: Self.calendar, now: Self.date(1, hour: 12)
        )
        try graph.context.save()
        let record = SessionLogStore.OneRepMaxPR(
            exerciseId: graph.squat.id, exerciseName: "Squat", newValue: 150, currentValue: 145,
            sourceWeight: 140, sourceReps: 3, sourceRPE: 8, sourceDate: Self.date(0, hour: 18)
        )
        let session = SessionContext(
            context: graph.context, allMetrics: try graph.context.fetch(FetchDescriptor<Exercise>()),
            snapshots: try graph.context.fetch(FetchDescriptor<StrengthSnapshot>()), increment: 2.5
        )
        SessionLogStore().adoptRecord(record, profile: graph.profile, in: session, now: Self.now)
        let snapshots = try graph.context.fetch(FetchDescriptor<StrengthSnapshot>())
        let monday = PhysiologyResolver.snapshot(for: Self.date(0, hour: 20), in: snapshots)
        #expect(monday?.oneRepMaxes[graph.squat.id] == 150)
        #expect(PhysiologyResolver.snapshot(for: Self.now, in: snapshots)?.oneRepMaxes[graph.squat.id] == 150)
    }

    @Test("A file with kind \"log\" is detected and decoded")
    func sr_81b42f66_ak_jrfh_fileDecoding() throws {
        let graph = try makeGraph()
        let data = try graph.log([mondayEntry(graph)]).encoded()
        #expect(InterchangePlanKind.detect(data) == .log)
        let decoded = try InterchangeTrainingLog.decode(data).get()
        #expect(decoded.days.first?.exercises?.first?.sets[1].uncertainFields == [.weight])
    }

    @Test("A correction from the preview replaces the set and clears its uncertain marks")
    func sr_81b42f66_ak_pdwx_correction() throws {
        let graph = try makeGraph()
        let log = graph.log([mondayEntry(graph)])
        let corrected = log.correcting(day: 0, exercise: 0, set: 1, with: .init(reps: 5, weight: 147.5, rpe: 8.5,
                                                                              uncertain: ["weight"]))
        let set = try #require(corrected.days.first?.exercises?.first?.sets[1])
        #expect(set.weight == 147.5)
        #expect(set.rpe == 8.5)
        #expect(!set.isUncertain)
        #expect(log.correcting(day: 3, exercise: 0, set: 0, with: .init(reps: 1)) == log)
        let validated = try #require(try graph.validate(corrected).validatedLog)
        #expect(validated.uncertainSetCount == 0)
        #expect(!validated.warnings.map(\.code).contains(.logUncertainValues))
    }

    @Test("A closed block isn't filled")
    func sr_81b42f66_ak_jrfh_closedBlock() throws {
        let graph = try makeGraph()
        graph.block.isClosed = true
        try graph.context.save()
        #expect(codes(try graph.validate(graph.log([mondayEntry(graph)]))) == [.weekBlockClosed])
    }

    @Test("A day moved onto another strength day of the week is a warning")
    func sr_81b42f66_ak_q9ym_movedOntoAnotherDay() throws {
        let graph = try makeGraph()
        let validation = try graph.validate(graph.log([InterchangeTrainingLog.Day(
            dayId: graph.wednesday.id, date: Self.date(0, hour: 12),
            exercises: [InterchangeTrainingLog.Slot(exerciseId: graph.squat.id, sets: [.init(reps: 5, weight: 100)])]
        )]))
        #expect(validation.errors.isEmpty)
        #expect(validation.validatedLog?.warnings.map(\.code).contains(.weekSameDayStrength) == true)
    }

    @Test("A slot with a substitute takes the substitute's sets; the planned exercise becomes an extra")
    func sr_81b42f66_ak_pdwx_substitute() throws {
        let graph = try makeGraph()
        let squatSlot = try #require(graph.monday.sortedExercises.first)
        squatSlot.loggedExercise = graph.plank
        try graph.context.save()
        let log = graph.log([InterchangeTrainingLog.Day(dayId: graph.monday.id, exercises: [
            InterchangeTrainingLog.Slot(exerciseId: graph.squat.id, sets: [.init(reps: 5, weight: 100)]),
            InterchangeTrainingLog.Slot(exerciseId: graph.plank.id, sets: [.init(durationSeconds: 45)])
        ])])
        let validated = try #require(try graph.validate(log).validatedLog)
        #expect(validated.days.first?.exercises.map(\.isExtra) == [true, false])
        try graph.apply(validated)
        let exercises = try graph.reloaded(graph.monday).sortedExercises
        #expect(exercises.count == 3)
        #expect(exercises[0].sortedLoggedSets.first?.durationSeconds == 45)
        #expect(exercises.last?.exercise?.name == "Squat")
        #expect(exercises.last?.sortedLoggedSets.first?.weight == 100)
    }
}
