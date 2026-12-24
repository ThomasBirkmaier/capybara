import CapybaraMCPCore
import CapybaraTraining
import Foundation
import SwiftData
import Testing

/// Issue #1074: the running estimate in `weekly_series` and `block_review`, `compare_blocks` and the
/// signs for a deload. Every case is built in the app's own models and exported the way the app
/// does, so the MCP server reads exactly the file the phone writes.
@Suite("Looking back: running estimate, block comparison, signs for a deload")
@MainActor
struct RetrospectiveToolsTests {

    // MARK: - Building a history in the app

    /// A store with one athlete, a squat, a bench press and a paused squat.
    final class Store {
        let container: ModelContainer
        let context: ModelContext
        let profile: AthleteProfile
        let squat: Exercise
        let bench: Exercise
        let pausedSquat: Exercise
        private var blocks: [TrainingBlock] = []
        /// What the models keep internal: weeks per block, days per week, sets per slot.
        private var weeks: [UUID: Int] = [:]
        private var days: [UUID: Int] = [:]
        private var sets: [UUID: Int] = [:]

        init() throws {
            let config = ModelConfiguration(schema: PersistenceController.schema, isStoredInMemoryOnly: true)
            container = try ModelContainer(for: PersistenceController.schema, configurations: [config])
            context = container.mainContext
            profile = AthleteProfile()
            profile.name = "Alex"
            context.insert(profile)
            squat = Exercise()
            bench = Exercise()
            pausedSquat = Exercise()
            for (exercise, name, kind) in [
                (squat, "Squat", ExerciseKind.mainLift), (bench, "Bench Press", .mainLift),
                (pausedSquat, "Paused Squat", .variation)
            ] {
                exercise.name = name
                exercise.kind = kind
                exercise.profile = profile
                context.insert(exercise)
            }
            pausedSquat.oneRMBaseExerciseId = squat.id
            pausedSquat.oneRMFactor = 0.85
        }

        var exercises: [Exercise] { [squat, bench, pausedSquat] }

        @discardableResult
        func block(_ name: String, start: String, closed: Bool = false) -> TrainingBlock {
            let block = TrainingBlock()
            block.name = name
            block.startDate = RetrospectiveToolsTests.date(start)
            block.profile = profile
            if closed { block.isClosed = true }
            context.insert(block)
            blocks.append(block)
            return block
        }

        func week(_ block: TrainingBlock, _ name: String, deload: Bool? = nil) -> TrainingCycle {
            let cycle = TrainingCycle()
            cycle.name = name
            let count = weeks[block.id, default: 0]
            weeks[block.id] = count + 1
            cycle.isRoot = count == 0
            cycle.sortOrder = count
            cycle.isDeload = deload
            cycle.block = block
            context.insert(cycle)
            return cycle
        }

        func day(
            _ cycle: TrainingCycle, _ date: String, status: TrainingDayStatus = .completed, ride: Bool = false
        ) -> TrainingDay {
            let day = TrainingDay()
            day.date = RetrospectiveToolsTests.date(date + "T12:00:00.000+01:00")
            day.status = status
            day.sortOrder = days[cycle.id, default: 0]
            days[cycle.id] = day.sortOrder + 1
            if ride { day.sessionType = .cycling }
            day.cycle = cycle
            context.insert(day)
            return day
        }

        /// A slot of `exercise` planned at `rpe`, logged as `performed` when that differs.
        func slot(
            _ day: TrainingDay, _ exercise: Exercise, reps: Int = 5, rpe: Double = 8, sets: Int = 2,
            performed: Exercise? = nil
        ) -> PlannedExercise {
            let slot = PlannedExercise()
            slot.exercise = exercise
            slot.loggedExercise = performed
            slot.plannedSets = sets
            slot.plannedReps = reps
            slot.targetRPE = rpe
            slot.sortOrder = day.exercises.count
            slot.day = day
            context.insert(slot)
            return slot
        }

        /// One logged set; a weight of 0 is a skipped set.
        func log(_ slot: PlannedExercise, _ weight: Double, reps: Int = 5, rpe: Double?) {
            let set = LoggedSet()
            set.setIndex = sets[slot.id, default: 0]
            sets[slot.id] = set.setIndex + 1
            set.reps = weight > 0 ? reps : 0
            set.weight = weight
            set.rpe = rpe
            set.completedAt = weight > 0 ? slot.day?.date : nil
            set.exercise = slot
            context.insert(set)
        }

        /// The export as the app writes it on `now`, read back as the MCP server reads it.
        func queries(now: String = RetrospectiveToolsTests.now) throws -> ExchangeQueries {
            try context.save()
            let exportedAt = RetrospectiveToolsTests.date(now)
            let export = InterchangeExportBuilder.build(
                profile: profile, exercises: exercises, snapshots: [], blocks: blocks,
                metadata: .init(exportedAt: exportedAt, appVersion: "1.0 (1)", unitPreference: .kg)
            )
            let contextFile = InterchangeCompactExport.context(
                from: export, generation: 1, historyGeneration: nil, historyCurrent: true
            )
            return ExchangeQueries(
                data: ExchangeData(context: contextFile, history: nil),
                calendar: RetrospectiveToolsTests.calendar, now: exportedAt
            )
        }

        /// The app's running estimate of `lift` after every measured day.
        func states(_ lift: Exercise) -> [OneRepMaxEstimate.State] {
            OneRepMaxEstimate.states(for: lift, calendar: RetrospectiveToolsTests.calendar)
        }
    }

    static let calendar = ExchangeFixture.calendar
    /// "Today" for every case: Wednesday 25 November 2026.
    static let now = "2026-11-25T12:00:00.000+01:00"

    static func date(_ text: String) -> Date {
        ExchangeDates.parse(text) ?? Date()
    }

    static func day(_ text: String) -> Date {
        calendar.startOfDay(for: date(text + "T12:00:00.000+01:00"))
    }

    static func tenth(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    /// The rows of a table given as `columns` and `rows`, by column name.
    static func table(_ columns: JSONValue?, _ rows: JSONValue?) -> [[String: JSONValue]] {
        ExchangeQueriesTests.objects(.object(["columns": columns ?? .null, "rows": rows ?? .null]))
    }

    static func exercise(_ review: JSONValue, _ name: String) -> JSONValue? {
        guard case .array(let all)? = review["exercises"] else { return nil }
        return all.first { $0["name"]?.stringValue == name }
    }

    // MARK: SR-17c036 Show Claude each lift's running estimate per week and block

    @Test("A week carries the estimate after its last rated day; a week without a rated set carries none")
    func sr_fba32c17c036_ak_t75d_weeklyEstimate() throws {
        let store = try Store()
        let block = store.block("Autumn", start: "2026-11-02T00:00:00.000+01:00")
        let first = store.week(block, "W1")
        let monday = store.slot(store.day(first, "2026-11-03"), store.bench)
        store.log(monday, 100, rpe: 8)
        store.log(monday, 100, rpe: 8.5)
        let thursday = store.slot(store.day(first, "2026-11-05"), store.bench)
        store.log(thursday, 105, rpe: 9)
        let unrated = store.slot(store.day(store.week(block, "W2"), "2026-11-10"), store.bench)
        store.log(unrated, 100, rpe: nil)
        let queries = try store.queries()

        let range = Self.date("2026-10-01T00:00:00.000+01:00")...Self.date("2026-12-31T00:00:00.000+01:00")
        let series = queries.weeklySeries(exercise: nil, in: range, includeRides: false, includeMuscles: false)
        let rows = Self.table(series["liftColumns"], series["lifts"]?["Bench Press"])
        #expect(rows.count == 2)
        let state = try #require(store.states(store.bench).last)
        #expect(state.date == Self.day("2026-11-05"))
        #expect(rows.first?["week"]?.stringValue == "W1")
        #expect(rows.first?["estimateKg"]?.doubleValue == Self.tenth(state.kilograms))
        #expect(rows.first?["estimateBand"]?.doubleValue == Self.tenth(state.band))
        // The week's best e1RM stays beside it.
        #expect(rows.first?["e1rmKg"]?.doubleValue != nil)
        #expect(rows.last?["week"]?.stringValue == "W2")
        #expect(rows.last?["estimateKg"]?.isNull == true)
        #expect(rows.last?["estimateBand"]?.isNull == true)
        _ = store.container
    }

    @Test("A block's lift runs from the estimate after its first to after its last rated day")
    func sr_fba32c17c036_ak_qxsb_blockReviewEstimate() throws {
        let store = try Store()
        let block = store.block("Autumn", start: "2026-11-02T00:00:00.000+01:00")
        let first = store.week(block, "W1")
        store.log(store.slot(store.day(first, "2026-11-03"), store.bench), 100, rpe: 8)
        store.log(store.slot(store.day(first, "2026-11-05"), store.bench), 102.5, rpe: 8)
        store.log(store.slot(store.day(store.week(block, "W2"), "2026-11-10"), store.bench), 105, rpe: 8)
        let review = try store.queries().blockReview(try store.queries().resolveBlock("Autumn"))

        let bench = try #require(Self.exercise(review, "Bench Press"))
        let estimate = try #require(bench["estimate"])
        let states = store.states(store.bench)
        let start = try #require(states.first)
        let end = try #require(states.last)
        #expect(estimate["start"]?["date"]?.stringValue == "2026-11-03")
        #expect(estimate["end"]?["date"]?.stringValue == "2026-11-10")
        #expect(estimate["start"]?["kg"]?.doubleValue == Self.tenth(start.kilograms))
        #expect(estimate["start"]?["band"]?.doubleValue == Self.tenth(start.band))
        #expect(estimate["end"]?["kg"]?.doubleValue == Self.tenth(end.kilograms))
        #expect(estimate["end"]?["band"]?.doubleValue == Self.tenth(end.band))
        #expect(estimate["changeKg"]?.doubleValue == Self.tenth(end.kilograms - start.kilograms))
        #expect(estimate["changePercent"]?.doubleValue
            == Self.tenth((end.kilograms - start.kilograms) / start.kilograms * 100))
        // The weekly best e1RMs stay beside the estimate.
        guard case .array(let weeks)? = bench["e1rmByWeek"] else {
            Issue.record("no e1rmByWeek")
            return
        }
        #expect(weeks.count == 2)
        _ = store.container
    }

    @Test("The block review's start and end equal the app's block page")
    func sr_fba32c17c036_ak_hvpr_sameAsAppBlockPage() throws {
        let store = try Store()
        let block = store.block("Autumn", start: "2026-10-05T00:00:00.000+02:00")
        let first = store.week(block, "W1")
        let monday = store.day(first, "2026-10-06")
        let squat = store.slot(monday, store.squat, sets: 3)
        store.log(squat, 140, rpe: 8)
        store.log(squat, 140, rpe: 8.5)     // same group: no second measurement
        store.log(squat, 150, reps: 3, rpe: 9)
        let bench = store.slot(monday, store.bench)
        store.log(bench, 95, rpe: nil)      // unrated ramp-up
        store.log(bench, 100, rpe: 8)
        let second = store.week(block, "W2")
        let thursday = store.day(second, "2026-10-15")
        let squatAgain = store.slot(thursday, store.squat)
        store.log(squatAgain, 145, rpe: 8.5)
        store.log(squatAgain, 0, rpe: nil)  // skipped
        // Planned as the paused squat, done as the squat: counts for the squat.
        let swapped = store.slot(thursday, store.pausedSquat, performed: store.squat)
        store.log(swapped, 130, reps: 6, rpe: 8)
        let third = store.day(store.week(block, "W3"), "2026-10-21")
        store.log(store.slot(third, store.squat), 150, reps: 4, rpe: 9)
        store.log(store.slot(third, store.bench), 105, reps: 3, rpe: 8.5)
        // An unfinished day's sets don't count.
        let open = store.day(store.week(block, "W4"), "2026-11-30", status: .planned)
        store.log(store.slot(open, store.squat), 180, reps: 1, rpe: 10)
        let queries = try store.queries()

        let app = BlockReview.review(
            of: block, blocks: [block], allMetrics: store.exercises, snapshots: [], profile: nil,
            today: Self.date(Self.now), calendar: Self.calendar
        )
        let review = queries.blockReview(try queries.resolveBlock("Autumn"))
        #expect(app.lifts.map(\.name) == ["Bench Press", "Squat"])
        for lift in app.lifts {
            let estimate = try #require(Self.exercise(review, lift.name)?["estimate"], "\(lift.name)")
            let start = try #require(lift.start)
            let end = try #require(lift.end)
            #expect(estimate["start"]?["date"]?.stringValue == ExchangeDates.day(start.date, calendar: Self.calendar))
            #expect(estimate["end"]?["date"]?.stringValue == ExchangeDates.day(end.date, calendar: Self.calendar))
            #expect(estimate["start"]?["kg"]?.doubleValue == Self.tenth(start.value), "\(lift.name)")
            #expect(estimate["end"]?["kg"]?.doubleValue == Self.tenth(end.value), "\(lift.name)")
            #expect(estimate["start"]?["band"]?.doubleValue == lift.startBand.map(Self.tenth), "\(lift.name)")
            #expect(estimate["end"]?["band"]?.doubleValue == lift.endBand.map(Self.tenth), "\(lift.name)")
        }
        _ = store.container
    }

    // MARK: SR-4a2d89 Compare every block for Claude

    /// A closed block of fives in September and the running block of tens in November.
    private static func twoBlocks(_ store: Store) {
        let summer = store.block("Summer", start: "2026-09-07T00:00:00.000+02:00", closed: true)
        let summerWeek = store.week(summer, "W1")
        for date in ["2026-09-08", "2026-09-10"] {
            let slot = store.slot(store.day(summerWeek, date), store.squat, reps: 5, rpe: 8)
            store.log(slot, 140, reps: 5, rpe: 8)
            store.log(slot, 140, reps: 5, rpe: 9)
        }
        let autumn = store.block("Autumn", start: "2026-11-02T00:00:00.000+01:00")
        let autumnWeek = store.week(autumn, "W1")
        let slot = store.slot(store.day(autumnWeek, "2026-11-03"), store.squat, reps: 10, rpe: 7)
        store.log(slot, 110, reps: 10, rpe: 7)
        store.log(slot, 110, reps: 10, rpe: 8)
        _ = store.slot(store.day(autumnWeek, "2026-11-05", status: .skipped), store.squat, reps: 10, rpe: 7)
        _ = store.slot(store.day(store.week(autumn, "W2"), "2026-11-30", status: .planned), store.squat)
    }

    @Test("Every begun block appears once, oldest first, with its kind, effort and sessions")
    func sr_5f95304a2d89_ak_p8vm_compareBlocks() throws {
        let store = try Store()
        Self.twoBlocks(store)
        let result = try store.queries().compareBlocks()
        let blocks = Self.table(result["blockColumns"], result["blocks"])
        #expect(blocks.map { $0["block"]?.stringValue } == ["Summer", "Autumn"])
        let summer = try #require(blocks.first)
        #expect(summer["status"]?.stringValue == "closed")
        #expect(summer["meanReps"]?.doubleValue == 5)
        #expect(summer["plannedRpe"]?.doubleValue == 8)
        #expect(summer["loggedRpe"]?.doubleValue == 8.5)
        #expect(summer["strengthDone"]?.intValue == 2)
        #expect(summer["strengthPlanned"]?.intValue == 2)
        #expect(summer["strengthSkipped"]?.intValue == 0)
        #expect(summer["rideHoursPerWeek"]?.doubleValue == 0)
        let autumn = try #require(blocks.last)
        #expect(autumn["status"]?.stringValue == "active")
        #expect(autumn["meanReps"]?.doubleValue == 10)
        #expect(autumn["plannedRpe"]?.doubleValue == 7)
        #expect(autumn["loggedRpe"]?.doubleValue == 7.5)
        #expect(autumn["strengthDone"]?.intValue == 1)
        #expect(autumn["strengthPlanned"]?.intValue == 3)
        #expect(autumn["strengthSkipped"]?.intValue == 1)
        #expect(autumn["weeks"]?.intValue == 2)

        let lifts = Self.table(result["liftColumns"], result["lifts"])
        #expect(lifts.map { $0["block"]?.stringValue } == ["Summer", "Autumn"])
        #expect(lifts.allSatisfy { $0["lift"]?.stringValue == "Squat" })
        #expect(lifts.first?["hardSetsPerWeek"]?.doubleValue == 4)
        let states = store.states(store.squat)
        #expect(lifts.first?["startKg"]?.doubleValue == Self.tenth(states[0].kilograms))
        #expect(lifts.first?["endKg"]?.doubleValue == Self.tenth(states[1].kilograms))
        _ = store.container
    }

    @Test("A deload week leaves the means and the hard sets, but not the estimate's last day")
    func sr_5f95304a2d89_ak_sg3k_deloadLeftOut() throws {
        let store = try Store()
        let block = store.block("Autumn", start: "2026-10-26T00:00:00.000+01:00")
        for (week, date) in [("W1", "2026-10-27"), ("W2", "2026-11-03")] {
            let slot = store.slot(store.day(store.week(block, week), date), store.bench, reps: 5, rpe: 8, sets: 3)
            for _ in 0..<3 { store.log(slot, 100, reps: 5, rpe: 8) }
        }
        let deload = store.slot(
            store.day(store.week(block, "Deload", deload: true), "2026-11-10"), store.bench, reps: 3, rpe: 6, sets: 1
        )
        store.log(deload, 80, reps: 3, rpe: 6)
        let result = try store.queries().compareBlocks()

        let row = try #require(Self.table(result["blockColumns"], result["blocks"]).first)
        #expect(row["meanReps"]?.doubleValue == 5)
        #expect(row["loggedRpe"]?.doubleValue == 8)
        let lift = try #require(Self.table(result["liftColumns"], result["lifts"]).first)
        #expect(lift["lift"]?.stringValue == "Bench Press")
        #expect(lift["hardSetsPerWeek"]?.doubleValue == 3)
        let last = try #require(store.states(store.bench).last)
        #expect(last.date == Self.day("2026-11-10"))
        #expect(lift["endKg"]?.doubleValue == Self.tenth(last.kilograms))
        _ = store.container
    }

    @Test("Blocks not yet begun and the free rides are left out; from keeps the later blocks")
    func sr_5f95304a2d89_ak_k61y_leftOut() throws {
        let store = try Store()
        Self.twoBlocks(store)
        let future = store.block("Winter", start: "2026-12-07T00:00:00.000+01:00")
        _ = store.slot(store.day(store.week(future, "W1"), "2026-12-08", status: .planned), store.squat)
        let rides = store.block("Free rides", start: "2026-11-04T00:00:00.000+01:00")
        rides.holdsFreeRides = true
        let queries = try store.queries()

        let all = Self.table(queries.compareBlocks()["blockColumns"], queries.compareBlocks()["blocks"])
        #expect(all.map { $0["block"]?.stringValue } == ["Summer", "Autumn"])
        let from = queries.compareBlocks(from: Self.day("2026-10-01"))
        let later = Self.table(from["blockColumns"], from["blocks"])
        #expect(later.map { $0["block"]?.stringValue } == ["Autumn"])
        _ = store.container
    }

    // MARK: SR-a00a72 Show Claude the signs for a deload as figures

    @Test("The estimate now and three weeks ago, each dated and with its grown band")
    func sr_c62971a00a72_ak_rkvg_estimateNowAndBefore() throws {
        let store = try Store()
        let block = store.block("Autumn", start: "2026-10-19T00:00:00.000+02:00")
        for (index, date) in ["2026-10-26", "2026-11-05", "2026-11-23"].enumerated() {
            let week = store.week(block, "W\(index + 1)")
            store.log(store.slot(store.day(week, date), store.bench), 100 + 2.5 * Double(index), rpe: 8)
        }
        let readiness = try store.queries().readiness()

        let bench = try #require(readiness["lifts"]?["Bench Press"])
        let states = store.states(store.bench)
        let now = try #require(OneRepMaxEstimate.current(states, now: Self.date(Self.now), calendar: Self.calendar))
        let before = try #require(
            OneRepMaxEstimate.current(states, now: Self.day("2026-11-04"), calendar: Self.calendar)
        )
        #expect(readiness["asOf"]?.stringValue == "2026-11-25")
        #expect(bench["now"]?["date"]?.stringValue == "2026-11-23")
        #expect(bench["now"]?["kg"]?.doubleValue == Self.tenth(now.kilograms))
        #expect(bench["now"]?["band"]?.doubleValue == Self.tenth(now.band))
        #expect(bench["threeWeeksAgo"]?["date"]?.stringValue == "2026-10-26")
        #expect(bench["threeWeeksAgo"]?["kg"]?.doubleValue == Self.tenth(before.kilograms))
        #expect(bench["threeWeeksAgo"]?["band"]?.doubleValue == Self.tenth(before.band))
        // Grown by the nine days since the measurement, wider than the state itself.
        #expect(before.band > states[0].band)
        #expect(bench["changeKg"]?.doubleValue == Self.tenth(now.kilograms - before.kilograms))
        #expect(bench["changePercent"]?.doubleValue
            == Self.tenth((now.kilograms - before.kilograms) / before.kilograms * 100))
        _ = store.container
    }

    @Test("The first set's RPE against the plan for the last three weeks")
    func sr_c62971a00a72_ak_wjn8_rpeAgainstPlan() throws {
        let store = try Store()
        let block = store.block("Autumn", start: "2026-10-26T00:00:00.000+01:00")
        let weeks = [("2026-10-27", 8.0), ("2026-11-03", 8.5), ("2026-11-10", 8.0), ("2026-11-17", 9.0)]
        for (index, (date, rpe)) in weeks.enumerated() {
            let slot = store.slot(store.day(store.week(block, "W\(index + 1)"), date), store.bench, rpe: 8)
            store.log(slot, 100, rpe: rpe)
            store.log(slot, 100, rpe: rpe)
        }
        let readiness = try store.queries().readiness()

        guard case .array(let gaps)? = readiness["lifts"]?["Bench Press"]?["firstSetRpeMinusPlan"] else {
            Issue.record("no firstSetRpeMinusPlan")
            return
        }
        // A week starts on its first day.
        #expect(gaps.compactMap { $0["week"]?.stringValue } == ["2026-11-03", "2026-11-10", "2026-11-17"])
        #expect(gaps.compactMap { $0["diff"]?.doubleValue } == [0.5, 0, 1])
        _ = store.container
    }

    @Test("Fitness, fatigue and form of the last three weeks that have begun")
    func sr_c62971a00a72_ak_fdzn_formWeeks() throws {
        let store = try Store()
        let block = store.block("Autumn", start: "2026-10-19T00:00:00.000+02:00")
        for (index, date) in ["2026-10-20", "2026-10-27", "2026-11-03", "2026-11-10", "2026-11-17"].enumerated() {
            store.log(store.slot(store.day(store.week(block, "W\(index + 1)"), date), store.squat), 140, rpe: 8)
        }
        let queries = try store.queries()
        let readiness = queries.readiness()

        let load = try #require(queries.data.trainingLoad)
        let today = Self.date(Self.now)
        let expected = (load.weeks ?? [])
            .map { ExchangeData.Row(cells: $0, columns: load.columns.weeks) }
            .filter { ($0.date("week") ?? .distantFuture) <= today }
            .suffix(3)
        #expect(expected.count == 3)
        let rows = Self.table(readiness["formColumns"], readiness["form"])
        #expect(rows.count == 3)
        for (row, week) in zip(rows, expected) {
            #expect(row["week"]?.stringValue == week.date("week").map { ExchangeDates.day($0, calendar: Self.calendar) })
            #expect(row["fitness"]?.doubleValue == week.double("fitness").map(Self.tenth))
            #expect(row["fatigue"]?.doubleValue == week.double("fatigue").map(Self.tenth))
            #expect(row["form"]?.doubleValue == week.double("form").map(Self.tenth))
        }
        _ = store.container
    }

    @Test("Only the skipped and open sessions of the 14 days before today are listed and counted")
    func sr_c62971a00a72_ak_vshh_missedSessions() throws {
        let store = try Store()
        let block = store.block("Autumn", start: "2026-11-02T00:00:00.000+01:00")
        let first = store.week(block, "W1")
        _ = store.slot(store.day(first, "2026-11-05", status: .skipped), store.squat)
        let late = store.week(block, "W3")
        store.log(store.slot(store.day(late, "2026-11-18"), store.squat), 140, rpe: 8)
        _ = store.day(late, "2026-11-20", status: .planned, ride: true)
        _ = store.slot(store.day(late, "2026-11-22", status: .skipped), store.squat)
        _ = store.slot(store.day(store.week(block, "W4"), "2026-11-25", status: .planned), store.squat)
        let readiness = try store.queries().readiness()

        let rows = Self.table(readiness["missedColumns"], readiness["missed"])
        #expect(rows.map { $0["date"]?.stringValue } == ["2026-11-20", "2026-11-22"])
        #expect(rows.map { $0["kind"]?.stringValue } == ["ride", "strength"])
        #expect(rows.map { $0["status"]?.stringValue } == ["open", "skipped"])
        #expect(rows.allSatisfy { $0["block"]?.stringValue == "Autumn" })
        #expect(readiness["last14Days"]?["completed"]?.intValue == 1)
        #expect(readiness["last14Days"]?["skipped"]?.intValue == 1)
        #expect(readiness["last14Days"]?["open"]?.intValue == 1)
        _ = store.container
    }

    @Test("A closed block asked for by name shows no signs for a deload; the default does")
    func sr_c62971a00a72_ak_dppz_onlyForTheRunningBlock() throws {
        let store = try Store()
        Self.twoBlocks(store)
        let queries = try store.queries()
        #expect(try queries.reviewBlock("Summer")["readiness"] == nil)
        #expect(try queries.reviewBlock(nil)["readiness"]?["asOf"]?.stringValue == "2026-11-25")
        #expect(try queries.reviewBlock("Autumn")["readiness"] != nil)
        _ = store.container
    }
}
