import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #594: one training load for strength and the bike — the per-session formulas, the
/// fitness/fatigue/form curve, the weeks, the block figures and the reading from the models.
@Suite("TrainingLoad")
@MainActor
struct TrainingLoadTests {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    /// Monday 2025-01-06 00:00 UTC plus `day` days and `hour` hours.
    private func date(_ day: Int, hour: Double = 10) -> Date {
        Date(timeIntervalSince1970: 1_736_121_600 + Double(day) * 86_400 + hour * 3_600)
    }

    private func session(
        _ day: Int, _ kind: TrainingLoad.Kind, load: Double, seconds: Double = 3_600
    ) -> TrainingLoad.Session {
        TrainingLoad.Session(id: UUID(), date: date(day), kind: kind, method: .sessionRPE, seconds: seconds, load: load)
    }

    // MARK: - Formulas

    @Test("an hour at threshold and an hour of strength at RPE 10 both count 100")
    func sr_39b87bbb_ak_mm5g_scale() throws {
        let ride = try #require(TrainingLoad.powerLoad(seconds: 3_600, normalizedPower: 250, thresholdWatts: 250))
        #expect(abs(ride - 100) < 0.0001)
        #expect(abs(TrainingLoad.rpeLoad(seconds: 3_600, rpe: 10) - 100) < 0.0001)
        // The mockup's example: 70 min at RPE 8 ≈ 93.
        #expect(abs(TrainingLoad.rpeLoad(seconds: 70 * 60, rpe: 8) - 93.333) < 0.001)
        // Half an hour at 80 % FTP: 0.5 × 0.64 × 100.
        let easy = try #require(TrainingLoad.powerLoad(seconds: 1_800, normalizedPower: 200, thresholdWatts: 250))
        #expect(abs(easy - 32) < 0.0001)
    }

    @Test("heart rate is measured against 90 % of the maximum, and intensity is capped")
    func sr_39b87bbb_ak_mm5g_heartRateAndCap() throws {
        let load = try #require(TrainingLoad.heartRateLoad(seconds: 3_600, averageHeartRate: 171, maxHeartRate: 190))
        #expect(abs(load - 100) < 0.0001)
        // A wrong FTP of 100 W for a 300-W hour counts as 1.5², not 3².
        let capped = try #require(TrainingLoad.powerLoad(seconds: 3_600, normalizedPower: 300, thresholdWatts: 100))
        #expect(abs(capped - 225) < 0.0001)
    }

    @Test("a ride falls back from power to heart rate to RPE")
    func sr_39b87bbb_ak_mm5g_rideFallbacks() {
        let power = TrainingLoad.rideLoad(
            seconds: 3_600, normalizedPower: 250, thresholdWatts: 250, averageHeartRate: 150, maxHeartRate: 190, rpe: 3
        )
        #expect(power.method == .power)
        let heart = TrainingLoad.rideLoad(
            seconds: 3_600, normalizedPower: 250, thresholdWatts: nil, averageHeartRate: 171, maxHeartRate: 190, rpe: 3
        )
        #expect(heart.method == .heartRate)
        #expect(abs(heart.load - 100) < 0.0001)
        let rated = TrainingLoad.rideLoad(
            seconds: 3_600, normalizedPower: nil, thresholdWatts: 250, averageHeartRate: 150, maxHeartRate: nil, rpe: 6
        )
        #expect(rated.method == .sessionRPE)
        #expect(abs(rated.load - 60) < 0.0001)
        let unrated = TrainingLoad.rideLoad(
            seconds: 3_600, normalizedPower: nil, thresholdWatts: nil, averageHeartRate: nil, maxHeartRate: nil, rpe: nil
        )
        #expect(abs(unrated.load - 50) < 0.0001)
    }

    // MARK: - Curve and weeks

    @Test("fitness follows the load over 42 days, fatigue over 7, form is the difference")
    func sr_39b87bbb_ak_d7x0_curve() throws {
        let days = TrainingLoad.days([session(0, .ride, load: 84)], now: date(1), calendar: calendar)
        #expect(days.count == 2)
        // Both start at the mean daily load of the first 42 days (84 ÷ 42 = 2).
        let fitness = 2 + 82.0 / 42
        let fatigue = 2 + 82.0 / 7
        let first = try #require(days.first)
        #expect(abs(first.fitness - fitness) < 0.0001)
        #expect(abs(first.fatigue - fatigue) < 0.0001)
        #expect(abs(first.form - (fitness - fatigue)) < 0.0001)
        let second = try #require(days.last)
        #expect(second.total == 0)
        #expect(abs(second.fitness - fitness * 41 / 42) < 0.0001)
        #expect(abs(second.fatigue - fatigue * 6 / 7) < 0.0001)
        // Sessions after now don't count.
        #expect(TrainingLoad.days([session(5, .ride, load: 10)], now: date(1), calendar: calendar).isEmpty)
    }

    @Test("A session dated before 1990 stays out of the curves")
    func sr_39b87bbb_ak_hyz9_typoDate() throws {
        var typo = session(0, .strength, load: 500)
        typo.date = Date(timeIntervalSince1970: -55_000_000_000) // a year around 0227
        let days = TrainingLoad.days([typo, session(0, .ride, load: 84)], now: date(1), calendar: calendar)
        #expect(days.count == 2)
        let first = try #require(days.first)
        #expect(first.strength == 0)
        #expect(first.ride == 84)
        #expect(TrainingLoad.days([typo], now: date(1), calendar: calendar).isEmpty)
    }

    @Test("weeks start on Monday and split strength from ride")
    func sr_39b87bbb_ak_d7x0_weeks() throws {
        let sessions = [
            session(0, .strength, load: 90),
            session(2, .ride, load: 60, seconds: 5_400),
            session(6, .ride, load: 40, seconds: 1_800),
            session(7, .strength, load: 80)
        ]
        let days = TrainingLoad.days(sessions, now: date(8), calendar: calendar)
        let weeks = TrainingLoad.weeks(days: days, sessions: sessions, calendar: calendar)
        #expect(weeks.count == 2)
        let first = try #require(weeks.first)
        #expect(first.start == date(0, hour: 0))
        #expect(first.strength == 90)
        #expect(first.ride == 100)
        #expect(first.rideSessions == 2)
        #expect(first.rideSeconds == 7_200)
        #expect(first.fitness == days[6].fitness)
        let second = try #require(weeks.last)
        #expect(second.strength == 80)
        #expect(second.strengthSessions == 1)
        #expect(second.fitness == days[8].fitness)
    }

    // MARK: - Blocks

    @Test("block figures per week, the values the blocks are compared by")
    func sr_c49cf01dfdf2_ak_gy1s_blockFigures() throws {
        let previous = TrainingLoad.BlockWindow(id: UUID(), name: "Ride", start: date(0, hour: 0), end: date(14, hour: 0))
        let current = TrainingLoad.BlockWindow(
            id: UUID(), name: "Strength", start: date(14, hour: 0), end: date(28, hour: 0)
        )
        let sessions = [
            session(1, .ride, load: 100, seconds: 7_200), session(8, .ride, load: 100, seconds: 7_200),
            session(15, .ride, load: 60, seconds: 3_600), session(16, .strength, load: 90),
            session(22, .strength, load: 90)
        ]
        let bests = [
            TrainingLoad.RideBest(date: date(1), fiveMinutes: 320, twentyMinutes: 280),
            TrainingLoad.RideBest(date: date(15), fiveMinutes: 330, twentyMinutes: 266)
        ]
        let figures = TrainingLoad.blockFigures([previous, current], sessions: sessions, bests: bests)
        #expect(figures.count == 2)
        #expect(abs(figures[0].rideHoursPerWeek - 2) < 0.0001)
        #expect(abs(figures[0].rideLoadPerWeek - 100) < 0.0001)
        #expect(figures[0].strengthShare == 0)
        #expect(abs(figures[1].rideHoursPerWeek - 0.5) < 0.0001)
        #expect(abs(figures[1].strengthLoadPerWeek - 90) < 0.0001)
        #expect(figures[1].bestTwentyMinutes == 266)
        #expect(figures[1].bestFiveMinutes == 330)
    }

    // MARK: - Bars (issue #1003)

    @Test("each range covers its days in bars of a day, a week from Monday or a month")
    func sr_c00c98206867_ak_zvxn_rangesAndGrains() throws {
        let days = TrainingLoad.days([session(0, .strength, load: 70)], now: date(399), calendar: calendar)
        #expect(days.count == 400)
        func bars(_ range: TrainingLoad.ChartRange) -> [TrainingLoad.Bar] {
            TrainingLoad.bars(days: days, range: range, calendar: calendar)
        }

        let sixWeeks = bars(.sixWeeks)
        #expect(sixWeeks.count == 42)
        #expect(sixWeeks.first?.start == date(358, hour: 0))
        #expect(sixWeeks.allSatisfy { $0.days == 1 && $0.end.timeIntervalSince($0.start) == 86_400 })

        for (range, count) in [(TrainingLoad.ChartRange.sixMonths, 183), (.year, 365)] {
            let weeks = bars(range)
            #expect(weeks.first?.start == date(400 - count, hour: 0))
            #expect(weeks.reduce(0) { $0 + $1.days } == count)
            for bar in weeks.dropFirst() {
                #expect(calendar.component(.weekday, from: bar.start) == 2)
                #expect(bar.end.timeIntervalSince(bar.start) == 7 * 86_400)
            }
        }

        let months = bars(.all)
        #expect(months.first?.start == date(0, hour: 0))
        #expect(months.reduce(0) { $0 + $1.days } == 400)
        for bar in months.dropFirst() {
            #expect(calendar.component(.day, from: bar.start) == 1)
            #expect(calendar.dateInterval(of: .month, for: bar.start)?.end == bar.end)
        }
        // Six days of January 2025 are missing before the first session; February is whole.
        #expect(months.first?.days == 26)
        #expect(months.dropFirst().first?.days == 28)
    }

    @Test("a full week's bar is its mean daily load with the fitness and fatigue of its Sunday")
    func sr_c00c98206867_ak_fq7y_weekMean() throws {
        let sessions = [
            session(0, .strength, load: 80), session(3, .strength, load: 60),
            session(2, .ride, load: 70), session(9, .ride, load: 14)
        ]
        let days = TrainingLoad.days(sessions, now: date(10), calendar: calendar)
        let bars = TrainingLoad.bars(days: days, range: .sixMonths, calendar: calendar)
        #expect(bars.count == 2)
        let week = try #require(bars.first)
        #expect(week.days == 7)
        #expect(abs(week.strength - 20) < 0.0001)
        #expect(abs(week.ride - 10) < 0.0001)
        #expect(week.lastDay == date(6, hour: 0))
        #expect(week.fitness == days[6].fitness)
        #expect(week.fatigue == days[6].fatigue)
        #expect(week.form == days[6].form)
    }

    @Test("a cut first bar and the running bar divide only by their own days")
    func sr_c00c98206867_ak_pff8_partialBars() throws {
        // Six months back from day 199 (a Thursday) start on day 17, also a Thursday: the first week
        // holds Thursday to Sunday, and Monday's 1000 lie outside the range.
        let sessions = [
            session(0, .strength, load: 10), session(14, .strength, load: 1_000),
            session(17, .strength, load: 40), session(196, .ride, load: 30)
        ]
        let days = TrainingLoad.days(sessions, now: date(199), calendar: calendar)
        let bars = TrainingLoad.bars(days: days, range: .sixMonths, calendar: calendar)
        let first = try #require(bars.first)
        #expect(first.start == date(17, hour: 0))
        #expect(first.days == 4)
        #expect(abs(first.strength - 10) < 0.0001)
        #expect(first.end == date(21, hour: 0))
        let running = try #require(bars.last)
        #expect(running.start == date(196, hour: 0))
        #expect(running.days == 4)
        #expect(running.end == date(203, hour: 0))
        #expect(abs(running.ride - 7.5) < 0.0001)
        #expect(running.lastDay == date(199, hour: 0))
        #expect(running.fitness == days.last?.fitness)
        #expect(running.fatigue == days.last?.fatigue)
    }

    @Test("each block's change against the block before it, load per week included")
    func sr_c49cf01dfdf2_ak_gy1s_blockChanges() throws {
        let previous = TrainingLoad.BlockWindow(id: UUID(), name: "Ride", start: date(0, hour: 0), end: date(14, hour: 0))
        let current = TrainingLoad.BlockWindow(
            id: UUID(), name: "Strength", start: date(14, hour: 0), end: date(28, hour: 0)
        )
        let sessions = [
            session(1, .ride, load: 100, seconds: 7_200), session(8, .ride, load: 100, seconds: 7_200),
            session(15, .ride, load: 60, seconds: 3_600), session(16, .strength, load: 90),
            session(22, .strength, load: 90)
        ]
        let bests = [
            TrainingLoad.RideBest(date: date(1), fiveMinutes: 320, twentyMinutes: 280),
            TrainingLoad.RideBest(date: date(15), fiveMinutes: 330, twentyMinutes: 266)
        ]
        // Given out of order: the changes follow the start.
        let figures = TrainingLoad.blockFigures([current, previous], sessions: sessions, bests: bests)
        let changes = TrainingLoad.blockChanges(figures)
        let change = try #require(changes[current.id])
        // 100 ride a week before, 30 ride + 90 strength now.
        #expect(abs((change.load ?? 0) - 0.2) < 0.0001)
        #expect(abs((change.rideTime ?? 0) - -0.75) < 0.0001)
        #expect(abs((change.twentyMinutes ?? 0) - -0.05) < 0.0001)
        #expect(abs((change.fiveMinutes ?? 0) - 10.0 / 320) < 0.0001)
    }

    @Test("the first block, a block shorter than a week and values missing or 0 before have no change")
    func sr_c49cf01dfdf2_ak_ss32_missingChanges() throws {
        func figures(_ day: Int, rideHours: Double, strength: Double, twenty: Int?) -> TrainingLoad.BlockFigures {
            TrainingLoad.BlockFigures(
                window: TrainingLoad.BlockWindow(
                    id: UUID(), name: "Block", start: date(day, hour: 0), end: date(day + 14, hour: 0)
                ),
                weeks: 2, rideHoursPerWeek: rideHours, rideLoadPerWeek: rideHours * 50,
                strengthLoadPerWeek: strength, bestFiveMinutes: nil, bestTwentyMinutes: twenty
            )
        }
        let first = figures(0, rideHours: 0, strength: 0, twenty: nil)
        let second = figures(14, rideHours: 2, strength: 100, twenty: 250)
        let third = figures(28, rideHours: 1, strength: 100, twenty: nil)
        let changes = TrainingLoad.blockChanges([first, second, third])
        #expect(changes[first.id] == nil)
        let afterEmpty = try #require(changes[second.id])
        #expect(afterEmpty.load == nil)
        #expect(afterEmpty.rideTime == nil)
        #expect(afterEmpty.twentyMinutes == nil)
        #expect(afterEmpty.fiveMinutes == nil)
        let withoutPower = try #require(changes[third.id])
        #expect(withoutPower.twentyMinutes == nil)
        #expect(abs((withoutPower.rideTime ?? 0) - -0.5) < 0.0001)
        #expect(abs((withoutPower.load ?? 0) - (150.0 / 200 - 1)) < 0.0001)
        #expect(TrainingLoad.blockChanges([first]).isEmpty)
        // A block that started three days ago has no change yet.
        var young = figures(42, rideHours: 1, strength: 100, twenty: 250)
        young.window.end = date(45, hour: 0)
        #expect(TrainingLoad.blockChanges([second, young])[young.id] == nil)
    }

    @Test("a one-week block over the spring clock change still has its change (review CR22)")
    func sr_c49cf01dfdf2_ak_ss32_weekOverClockChange() throws {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        func midnight(_ day: Int) throws -> Date {
            try #require(berlin.date(from: DateComponents(year: 2027, month: 3, day: day)))
        }
        func figures(from start: Int, to end: Int) throws -> TrainingLoad.BlockFigures {
            TrainingLoad.BlockFigures(
                window: TrainingLoad.BlockWindow(
                    id: UUID(), name: "Block", start: try midnight(start), end: try midnight(end)
                ),
                weeks: 1, rideHoursPerWeek: 2, rideLoadPerWeek: 100,
                strengthLoadPerWeek: 100, bestFiveMinutes: nil, bestTwentyMinutes: nil
            )
        }
        // 28 Mar 2027 has 23 hours in Berlin: the week 22–29 Mar is an hour short of 7 × 24.
        let before = try figures(from: 15, to: 22)
        let over = try figures(from: 22, to: 29)
        #expect(TrainingLoad.blockChanges([before, over], calendar: berlin)[over.id] != nil)
    }

    @Test("normalized power and bests from a series with gaps")
    func sr_39b87bbb_ak_mm5g_seriesFigures() {
        let power: [Int?] = Array(repeating: 200, count: 600) + Array(repeating: nil, count: 60)
            + Array(repeating: 300, count: 300)
        let figures = RideFigureCache.figures(power: power)
        #expect(figures.fiveMinutes == 300)
        #expect(figures.twentyMinutes == nil)
        #expect((figures.normalizedPower ?? 0) > 233)
        #expect(RideFigureCache.figures(power: [nil, nil]) == RideFigureCache.Figures())
    }

    // MARK: - From the models

    private struct Store {
        var container: ModelContainer
        var profile: AthleteProfile
        var context: ModelContext { container.mainContext }
    }

    private func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile()
        profile.powerProfile = PowerProfile(thresholdWatts: 260, maxHeartRate: 190)
        container.mainContext.insert(profile)
        return Store(container: container, profile: profile)
    }

    private func makeBlock(_ store: Store, name: String) -> (TrainingBlock, TrainingCycle) {
        let block = TrainingBlock(); block.name = name; block.profile = store.profile
        store.context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; cycle.isRoot = true
        store.context.insert(cycle)
        return (block, cycle)
    }

    private func addStrengthDay(
        _ store: Store, cycle: TrainingCycle, day: Int, sets: Int, rpe: Double?, duration: Double?
    ) -> TrainingDay {
        let exercise = Exercise(); exercise.name = "Squat"; exercise.kind = .mainLift; exercise.target = .reps
        exercise.load = .loaded; exercise.profile = store.profile
        store.context.insert(exercise)
        let trainingDay = TrainingDay(); trainingDay.date = date(day); trainingDay.cycle = cycle
        trainingDay.status = .completed; trainingDay.durationSeconds = duration
        store.context.insert(trainingDay)
        let slot = PlannedExercise(); slot.exercise = exercise; slot.plannedSets = sets; slot.plannedReps = 5
        slot.day = trainingDay
        store.context.insert(slot)
        for index in 0..<sets {
            let set = LoggedSet(); set.setIndex = index; set.reps = 5; set.weight = 100; set.rpe = rpe
            set.completedAt = date(day).addingTimeInterval(Double(index) * 180)
            set.exercise = slot
            store.context.insert(set)
        }
        return trainingDay
    }

    private func addRideDay(_ store: Store, cycle: TrainingCycle, day: Int, power: Double?, ftp: Int?) -> TrainingDay {
        let trainingDay = TrainingDay(); trainingDay.date = date(day); trainingDay.cycle = cycle
        trainingDay.sessionType = .cycling
        trainingDay.status = .completed
        var result = RideResult(
            source: .trainer, startedAt: date(day), finishedAt: date(day).addingTimeInterval(3_600),
            durationSeconds: 3_600
        )
        result.normalizedPower = power
        trainingDay.rideResult = result
        if let ftp {
            trainingDay.rideScaling = AppliedRideScaling(profile: PowerProfile(thresholdWatts: ftp), scaling: DailyScaling())
        }
        store.context.insert(trainingDay)
        return trainingDay
    }

    @Test("strength: mean RPE × stopwatch minutes, else 3 min per set and RPE 7")
    func sr_39b87bbb_ak_r4cn_strengthFromModels() throws {
        let store = try makeStore()
        let (_, cycle) = makeBlock(store, name: "Strength")
        let timed = addStrengthDay(store, cycle: cycle, day: 0, sets: 4, rpe: 9, duration: 4_000)
        let untimed = addStrengthDay(store, cycle: cycle, day: 2, sets: 10, rpe: nil, duration: nil)
        let first = try #require(TrainingLoad.strengthSession(timed, exercises: []))
        #expect(abs(first.load - 4_000.0 / 60 * 9 / 6) < 0.0001)
        #expect((first.strain ?? 0) > 0)
        let second = try #require(TrainingLoad.strengthSession(untimed, exercises: []))
        #expect(second.seconds == 1_800)
        #expect(abs(second.load - 30 * 7 / 6) < 0.0001)
        let empty = TrainingDay()
        store.context.insert(empty)
        #expect(TrainingLoad.strengthSession(empty, exercises: []) == nil)
    }

    @Test("a stopwatch left running counts as four hours of strength at most")
    func sr_39b87bbb_ak_r4cn_strengthTimeIsCapped() throws {
        let store = try makeStore()
        let (_, cycle) = makeBlock(store, name: "Strength")
        let forgotten = addStrengthDay(store, cycle: cycle, day: 0, sets: 4, rpe: 6, duration: 6 * 3_600)
        let session = try #require(TrainingLoad.strengthSession(forgotten, exercises: []))
        #expect(session.seconds == 14_400)
        #expect(abs(session.load - 240.0 * 6 / 6) < 0.0001)
    }

    @Test("the export's block row carries the block's length in weeks with one decimal")
    func sr_e9f21fae_ak_v9jd_blockRowWeeks() throws {
        let window = TrainingLoad.BlockWindow(id: UUID(), name: "Base", start: date(0, hour: 0), end: date(30, hour: 0))
        let figures = try #require(TrainingLoad.blockFigures([window], sessions: [], bests: []).first)
        #expect(abs(figures.weeks - 30.0 / 7) < 0.0001)
        let row = InterchangeTrainingLoad.blockRow(figures)
        #expect(row[1] == .string("Base"))
        #expect(row[4] == .double(4.3))
    }

    @Test("the export's session row carries whole minutes and the strain with one decimal")
    func sr_e9f21fae_ak_v9jd_sessionRowRounding() {
        let session = TrainingLoad.Session(
            id: UUID(), date: date(0), kind: .strength, method: .sessionRPE, seconds: 3_600, load: 70,
            strain: 12.34
        )
        let row = InterchangeTrainingLoad.sessionRow(session)
        #expect(row[4] == .int(60))
        #expect(row[5] == .int(70))
        #expect(row[7] == .double(12.3))
    }

    @Test("a stopwatch that only timed the typing counts 3 min per set instead")
    func sr_39b87bbb_ak_r4cn_strengthLoggedAfterwards() throws {
        let store = try makeStore()
        let (_, cycle) = makeBlock(store, name: "Strength")
        let typed = addStrengthDay(store, cycle: cycle, day: 0, sets: 10, rpe: 8, duration: 129)
        let session = try #require(TrainingLoad.strengthSession(typed, exercises: []))
        #expect(session.seconds == 1_800)
        #expect(abs(session.load - 30 * 8 / 6) < 0.0001)
        // 30 s per set is the shortest time still taken as trained.
        let brisk = addStrengthDay(store, cycle: cycle, day: 2, sets: 10, rpe: 8, duration: 300)
        #expect(try #require(TrainingLoad.strengthSession(brisk, exercises: [])).seconds == 300)
    }

    @Test("a reopened ride and a ride without time are no sessions; a ride without a recording has no bests")
    func sr_39b87bbb_ak_j69b_unfinishedRidesDontCount() throws {
        let store = try makeStore()
        let (block, cycle) = makeBlock(store, name: "Ride")
        let ridden = addRideDay(store, cycle: cycle, day: 0, power: 240, ftp: 240)
        let reopened = addRideDay(store, cycle: cycle, day: 1, power: 240, ftp: 240)
        reopened.status = .planned
        let empty = addRideDay(store, cycle: cycle, day: 2, power: nil, ftp: nil)
        empty.rideResult = RideResult(
            source: .trainer, startedAt: date(2), finishedAt: date(2), durationSeconds: 0
        )
        try store.context.save()

        let sessions = TrainingLoad.sessions(profile: store.profile, blocks: [block], rides: [], exercises: [])
        #expect(sessions.map(\.id) == [ridden.id])
        #expect(TrainingLoad.rideBests(blocks: [block], rides: []).isEmpty)
    }

    @Test("rides use the FTP they were ridden with; an imported ride the last known one")
    func sr_39b87bbb_ak_mm5g_ridesFromModels() throws {
        let store = try makeStore()
        let (_, cycle) = makeBlock(store, name: "Ride")
        let ridden = addRideDay(store, cycle: cycle, day: 0, power: 240, ftp: 240)
        _ = addRideDay(store, cycle: cycle, day: 3, power: 250, ftp: 250)
        let imported = ExternalActivity()
        imported.sport = .ride
        imported.startDate = date(5)
        imported.elapsedSeconds = 3_600
        imported.movingSeconds = 3_600
        imported.averagePower = 250
        store.context.insert(imported)
        let run = ExternalActivity()
        run.sport = .run
        run.startDate = date(5)
        run.elapsedSeconds = 3_600
        store.context.insert(run)

        let overview = TrainingLoad.overview(
            profile: store.profile, blocks: [cycle.block].compactMap { $0 }, activities: [imported, run],
            exercises: [], snapshots: [], now: date(6), calendar: calendar
        )
        #expect(overview.sessions.count == 3)
        let first = try #require(overview.sessions.first { $0.id == ridden.id })
        #expect(first.method == .power)
        #expect(abs(first.load - 100) < 0.0001)
        let outside = try #require(overview.sessions.first { $0.id == imported.id })
        #expect(outside.imported)
        #expect(abs(outside.load - 100) < 0.0001)   // 250 W against the 250 W of day 3
        #expect(overview.days.count == 7)
        #expect(overview.blocks.count == 1)
    }

    @Test("blocks start on their first day, run until now and leave the free-ride container out")
    func sr_39b87bbb_ak_d7x0_windows() throws {
        let store = try makeStore()
        let (done, doneCycle) = makeBlock(store, name: "Done")
        _ = addStrengthDay(store, cycle: doneCycle, day: 0, sets: 3, rpe: 8, duration: 3_600)
        _ = addStrengthDay(store, cycle: doneCycle, day: 6, sets: 3, rpe: 8, duration: 3_600)
        let (running, runningCycle) = makeBlock(store, name: "Running")
        _ = addStrengthDay(store, cycle: runningCycle, day: 7, sets: 3, rpe: 8, duration: 3_600)
        let future = TrainingDay(); future.date = date(20); future.cycle = runningCycle
        store.context.insert(future)
        let (free, freeCycle) = makeBlock(store, name: "")
        free.holdsFreeRides = true
        _ = addRideDay(store, cycle: freeCycle, day: 3, power: 200, ftp: 250)
        let (planned, plannedCycle) = makeBlock(store, name: "Later")
        let later = TrainingDay(); later.date = date(30); later.cycle = plannedCycle
        store.context.insert(later)

        let windows = TrainingLoad.blockWindows(
            [planned, free, running, done], exercises: [], snapshots: [], now: date(10), calendar: calendar
        )
        #expect(windows.map(\.name) == ["Done", "Running"])
        #expect(windows[0].start == date(0, hour: 0))
        #expect(windows[0].end == date(7, hour: 0))
        #expect(windows[1].end == date(10))
        // The free ride still counts as load.
        let overview = TrainingLoad.overview(
            profile: store.profile, blocks: [planned, free, running, done], activities: [],
            exercises: [], snapshots: [], now: date(10), calendar: calendar
        )
        #expect(overview.sessions.filter { $0.kind == .ride }.count == 1)
        #expect(overview.figures.max { $0.window.start < $1.window.start }?.id == running.id)
    }

    @Test("a block that ended early stops after its last trained day (review 54)", arguments: [true, false])
    func sr_c49cf01dfdf2_ak_r3jq_endedBlockStopsAtItsLastTrainedDay(closed: Bool) throws {
        let store = try makeStore()
        let (early, earlyCycle) = makeBlock(store, name: "Early")
        early.isClosed = closed ? true : nil
        _ = addStrengthDay(store, cycle: earlyCycle, day: 0, sets: 3, rpe: 8, duration: 3_600)
        _ = addStrengthDay(store, cycle: earlyCycle, day: 2, sets: 3, rpe: 8, duration: 3_600)
        for day in [4, 7, 9, 11, 14, 16, 18, 21, 23, 25] {
            let open = TrainingDay(); open.date = date(day); open.cycle = earlyCycle
            store.context.insert(open)
        }
        let deload = TrainingCycle(); deload.block = early; deload.sortOrder = 1; deload.isDeload = true
        store.context.insert(deload)
        let deloadDay = TrainingDay(); deloadDay.date = date(28); deloadDay.cycle = deload
        store.context.insert(deloadDay)
        let (next, nextCycle) = makeBlock(store, name: "Next")
        for day in [4, 7, 9, 11] {
            _ = addStrengthDay(store, cycle: nextCycle, day: day, sets: 3, rpe: 8, duration: 3_600)
        }
        let upcoming = TrainingDay(); upcoming.date = date(14); upcoming.cycle = nextCycle
        store.context.insert(upcoming)

        let overview = TrainingLoad.overview(
            profile: store.profile, blocks: [early, next], activities: [], exercises: [], snapshots: [],
            now: date(12), calendar: calendar
        )
        let window = try #require(overview.blocks.first { $0.id == early.id })
        #expect(window.end == date(3, hour: 0))
        #expect(window.deloads.isEmpty)
        let figures = try #require(overview.figures.first { $0.id == early.id })
        let inside = overview.sessions.filter { $0.date >= window.start && $0.date < window.end }
        #expect(inside.count == 2)
        #expect(figures.strengthLoadPerWeek == inside.reduce(0) { $0 + $1.load })
        #expect(overview.blocks.first { $0.id == next.id }?.end == date(12))
    }

    @Test("a coached athlete's blocks don't count for the own profile")
    func sr_39b87bbb_ak_j69b_ownProfileOnly() throws {
        let store = try makeStore()
        let other = AthleteProfile()
        store.context.insert(other)
        let block = TrainingBlock(); block.profile = other
        store.context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block
        store.context.insert(cycle)
        _ = addStrengthDay(store, cycle: cycle, day: 0, sets: 3, rpe: 8, duration: 3_600)
        let overview = TrainingLoad.overview(
            profile: store.profile, blocks: [block], activities: [], exercises: [], snapshots: [],
            now: date(3), calendar: calendar
        )
        #expect(overview.sessions.isEmpty)
        #expect(overview.days.isEmpty)
    }

    // MARK: - Export

    @Test("the context carries weeks, blocks and recent sessions; the history every session")
    func sr_e9f21fae_ak_v9jd_export() throws {
        let store = try makeStore()
        let (block, cycle) = makeBlock(store, name: "Strength")
        _ = addStrengthDay(store, cycle: cycle, day: 0, sets: 3, rpe: 8, duration: 3_600)
        _ = addStrengthDay(store, cycle: cycle, day: 70, sets: 3, rpe: 8, duration: 3_600)
        let snapshot = InterchangeExportBuilder.build(
            profile: store.profile, exercises: [], snapshots: [], blocks: [block],
            metadata: .init(exportedAt: date(71), appVersion: "1", unitPreference: .kg)
        )
        let load = try #require(snapshot.trainingLoad)
        #expect(load.sessions.count == 2)
        #expect(load.sessions.allSatisfy { $0.count == load.columns.sessions.count })
        #expect(load.weeks?.allSatisfy { $0.count == load.columns.weeks.count } == true)
        #expect(load.blocks?.count == 1)

        let context = InterchangeCompactExport.context(
            from: snapshot, generation: 1, historyGeneration: 1, historyCurrent: true
        )
        #expect(context.trainingLoad?.sessions.count == 1)
        #expect(context.trainingLoad?.weeks?.isEmpty == false)
        let history = InterchangeCompactExport.history(from: snapshot, generation: 1)
        #expect(history.trainingLoad?.sessions.count == 2)
        // Issue #649: the history holds the weeks older than eight weeks, the context the recent ones.
        let historyWeeks = try #require(history.trainingLoad?.weeks)
        #expect(!historyWeeks.isEmpty)
        #expect(historyWeeks.count < (load.weeks?.count ?? 0))
        #expect(context.trainingLoad?.weeks?.count == load.weeks?.count)

        let data = try InterchangeExportEncoder.encodeCompact(context)
        let decoded = try InterchangeExportEncoder.decodeCompact(InterchangeCompactExport.Context.self, from: data)
        #expect(decoded.trainingLoad?.sessions.count == 1)
    }

    @Test("issue #649: the context keeps the last 26 weeks, the history the weeks older than 8")
    func sr_e9f21fae_ak_v9jd_splitWeeks() throws {
        let exportedAt = date(400)
        func row(_ day: Int) -> [InterchangeCompactExport.Cell] {
            [.string(InterchangeExportEncoder.formatDate(date(day, hour: 0)))]
        }
        // Weeks at 400 − 300, 400 − 100 and 400 − 14 days; blocks ending at the same days.
        var load = InterchangeTrainingLoad(
            weeks: [row(100), row(300), row(386)], blocks: nil, sessions: [row(100), row(386)]
        )
        load.columns.weeks = ["week"]
        load.columns.sessions = ["date"]
        load.columns.blocks = ["blockId", "name", "start", "end"]
        load.blocks = [100, 300, 386].map { day in [.string("id"), .string("B"), .null] + row(day) }

        let context = load.context(
            sessionsSince: date(344), weeksSince: InterchangeCompactExport.contextSeriesCutoff(exportedAt)
        )
        #expect(context.weeks == [row(300), row(386)])
        #expect(context.blocks?.count == 2)
        #expect(context.sessions == [row(386)])
        let history = load.history(weeksBefore: InterchangeCompactExport.historySeriesCutoff(exportedAt))
        #expect(history.weeks == [row(100), row(300)])
        #expect(history.blocks?.count == 2)
        #expect(history.sessions.count == 2)

        var series = InterchangeWeeklySeries(lifts: ["A": [row(100)], "B": [row(386)]], rides: [row(300)])
        series.columns.lifts = ["weekStart"]
        series.columns.rides = ["weekStart"]
        let recent = series.weeks { $0 >= InterchangeCompactExport.contextSeriesCutoff(exportedAt) }
        #expect(Array(recent.lifts.keys) == ["B"])
        #expect(recent.rides == [row(300)])
    }

    // MARK: - Low form (issue #1101)

    @Test("form is marked only below −30 % of the fitness, not merely below zero")
    func sr_0ae545_ak_n26z_lowFormAgainstFitness() {
        #expect(!TrainingLoad.isFormLow(form: -10, fitness: 50))
        #expect(!TrainingLoad.isFormLow(form: -15, fitness: 50))
        #expect(TrainingLoad.isFormLow(form: -16, fitness: 50))
        #expect(!TrainingLoad.isFormLow(form: 5, fitness: 50))
        let day = TrainingLoad.Day(date: Date(), strength: 0, ride: 0, fitness: 50, fatigue: 66)
        #expect(day.isFormLow)
    }

    @Test("a form shown as 0 is never marked; without fitness any form shown below zero is")
    func sr_0ae545_ak_qt32_lowFormEdges() {
        #expect(!TrainingLoad.isFormLow(form: -0.4, fitness: 0))
        #expect(TrainingLoad.isFormLow(form: -3, fitness: 0))
    }
}
