import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `TodayOverview` (issue #512): what the Today tab shows for the running block — today's
/// sessions, missed ones, the next one, the week row — and when "Move to today" is offered.
@Suite("TodayOverview")
struct TodayOverviewTests {

    /// A fixed UTC Gregorian calendar so weekday math never depends on the test machine.
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    /// Wednesday, 25 Nov 2026, 10:00 UTC.
    private var today: Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 10)) ?? Date()
    }

    private func day(
        _ offset: Int, hour: Int = 9, status: TrainingDayStatus = .planned, cycling: Bool = false
    ) -> TodayOverview.Candidate {
        let start = calendar.startOfDay(for: today)
        let date = calendar.date(byAdding: DateComponents(day: offset, hour: hour), to: start) ?? start
        return TodayOverview.Candidate(id: UUID(), date: date, status: status, isCycling: cycling)
    }

    private func overview(_ days: [TodayOverview.Candidate]) -> TodayOverview.Overview {
        TodayOverview.overview(days: days, today: today, calendar: calendar)
    }

    // MARK: - Today, missed, next

    @Test("Every planned session dated today is listed, strength and ride, in date order")
    func sr_d81df3b0_ak_mcb4_allSessionsToday() {
        let ride = day(0, hour: 18, cycling: true)
        let strength = day(0, hour: 7)
        let result = overview([ride, strength, day(2)])
        #expect(result.today == [strength.id, ride.id])
    }

    @Test("A missed day is only a hint: it never replaces today's session")
    func sr_1b63bc66_ak_ktxs_missedDoesNotReplaceToday() {
        let missed = day(-2)
        let todays = day(0)
        let result = overview([missed, todays])
        #expect(result.today == [todays.id])
        #expect(result.missed == [missed.id])
    }

    @Test("Missed days are listed oldest first; completed and skipped earlier days are not missed")
    func sr_1b63bc66_ak_ktxs_missedOldestFirst() {
        let older = day(-2)
        let newer = day(-1)
        let result = overview([newer, day(-1, status: .completed), day(-2, status: .skipped), older])
        #expect(result.missed == [older.id, newer.id])
    }

    @Test("Without a session today the next planned one after today is offered")
    func sr_d81df3b0_ak_mcb4_nextAfterToday() {
        let next = day(1)
        let result = overview([day(-1), day(3), next, day(0, status: .completed)])
        #expect(result.today.isEmpty)
        #expect(result.next == next.id)
    }

    @Test("Sessions already done today are reported separately")
    func sr_d81df3b0_ak_g326_completedToday() {
        let done = day(0, status: .completed)
        let result = overview([done, day(0, status: .skipped)])
        #expect(result.completedToday == [done.id])
        #expect(result.today.isEmpty)
        #expect(result.next == nil)
    }

    @Test("An empty block has nothing for today and an empty but complete week")
    func sr_d81df3b0_ak_g326_emptyBlock() {
        let result = overview([])
        #expect(result.today.isEmpty && result.missed.isEmpty && result.next == nil)
        #expect(result.week.count == 7)
        #expect(result.week.allSatisfy { $0.sessions.isEmpty })
    }

    // MARK: - Week row

    @Test("The week runs Monday to Sunday around today and marks today")
    func sr_d81df3b0_ak_ftw8_weekIsMondayAnchored() {
        let result = overview([])
        #expect(result.week.map(\.weekday) == Array(0..<7))
        #expect(calendar.component(.weekday, from: result.week[0].date) == 2) // Monday
        #expect(result.week.firstIndex(where: \.isToday) == 2) // Wednesday
    }

    @Test("Each day carries its sessions with their state; other weeks stay out")
    func sr_d81df3b0_ak_ftw8_weekStates() {
        let missed = day(-2)                          // Monday
        let ridden = day(-1, status: .completed, cycling: true) // Tuesday
        let todays = day(0)                           // Wednesday
        let upcoming = day(2, cycling: true)          // Friday
        let skipped = day(4, status: .skipped)        // Sunday
        let lastWeek = day(-3)                        // previous Sunday
        let nextWeek = day(5)                         // next Monday
        let week = overview([missed, ridden, todays, upcoming, skipped, lastWeek, nextWeek]).week
        #expect(week[0].sessions == [.init(id: missed.id, isCycling: false, state: .missed)])
        #expect(week[1].sessions == [.init(id: ridden.id, isCycling: true, state: .completed)])
        #expect(week[2].sessions == [.init(id: todays.id, isCycling: false, state: .today)])
        #expect(week[3].sessions.isEmpty)
        #expect(week[4].sessions == [.init(id: upcoming.id, isCycling: true, state: .upcoming)])
        #expect(week[6].sessions == [.init(id: skipped.id, isCycling: false, state: .skipped)])
        let shown = Set(week.flatMap(\.sessions).map(\.id))
        #expect(!shown.contains(lastWeek.id) && !shown.contains(nextWeek.id))
    }

    // MARK: - Move to today

    @Test("A missed day may move to today when nothing of its kind lies in between")
    func sr_1b63bc66_ak_dxdp_moveAllowed() {
        let missed = day(-2)
        let rideBetween = day(-1, cycling: true)
        #expect(TodayOverview.canMoveToToday(missed.id, in: [missed, rideBetween, day(1)], today: today, calendar: calendar))
    }

    @Test("A later day of the same kind in between blocks the move, a skipped one does not")
    func sr_1b63bc66_ak_dxdp_moveBlockedBySameKind() {
        let missed = day(-3)
        let done = day(-1, status: .completed)
        #expect(!TodayOverview.canMoveToToday(missed.id, in: [missed, done], today: today, calendar: calendar))
        let skipped = day(-1, status: .skipped)
        #expect(TodayOverview.canMoveToToday(missed.id, in: [missed, skipped], today: today, calendar: calendar))
    }

    @Test("A day of the same kind already on today blocks the move")
    func sr_1b63bc66_ak_dxdp_moveBlockedByToday() {
        let missed = day(-1)
        let todays = day(0, hour: 18)
        #expect(!TodayOverview.canMoveToToday(missed.id, in: [missed, todays], today: today, calendar: calendar))
        let ride = day(0, cycling: true)
        #expect(TodayOverview.canMoveToToday(missed.id, in: [missed, ride], today: today, calendar: calendar))
    }

    @Test("Only a planned day from before today can move")
    func sr_1b63bc66_ak_dxdp_moveOnlyMissed() {
        let todays = day(0)
        let future = day(2)
        let finished = day(-1, status: .completed)
        let days = [todays, future, finished]
        #expect(!TodayOverview.canMoveToToday(todays.id, in: days, today: today, calendar: calendar))
        #expect(!TodayOverview.canMoveToToday(future.id, in: days, today: today, calendar: calendar))
        #expect(!TodayOverview.canMoveToToday(finished.id, in: days, today: today, calendar: calendar))
        #expect(!TodayOverview.canMoveToToday(UUID(), in: days, today: today, calendar: calendar))
    }

    @Test("Moving keeps the time of day")
    func sr_1b63bc66_ak_dxdp_movedDateKeepsTime() {
        let missed = day(-2, hour: 17)
        let moved = TodayOverview.movedToToday(missed.date, today: today, calendar: calendar)
        #expect(calendar.isDate(moved, inSameDayAs: today))
        #expect(calendar.component(.hour, from: moved) == 17)
    }

    // MARK: - Ride headline

    @Test("The ride's headline power is its hardest segment's range")
    func sr_f61f4c1f_ak_bpdb_peakPower() {
        let segments = [
            RideSegment(name: "Warm-up", seconds: 600, mode: .free, power: .init(120, 150)),
            RideSegment(name: "Threshold", seconds: 480, mode: .erg, power: .init(250, 270)),
            RideSegment(name: "Easy", seconds: 240, mode: .free)
        ]
        #expect(TodayOverview.peakPower(of: segments) == .init(250, 270))
        #expect(TodayOverview.peakPower(of: [RideSegment(name: "Free", seconds: 600, mode: .free)]) == nil)
    }
}

/// `TodaySessionPreview` (issue #512): the read-only exercise lines of today's strength card.
@Suite("TodaySessionPreview")
@MainActor
struct TodaySessionPreviewTests {

    private struct Fixture {
        let day: TrainingDay
        let block: TrainingBlock
    }

    private func makeDay(in context: ModelContext) -> Fixture {
        let block = TrainingBlock()
        context.insert(block)
        let cycle = TrainingCycle()
        cycle.block = block
        block.cycles.append(cycle)
        context.insert(cycle)
        let day = TrainingDay()
        day.cycle = cycle
        cycle.days.append(day)
        context.insert(day)
        return Fixture(day: day, block: block)
    }

    @discardableResult
    private func add(
        _ name: String, load: SetLoad = .loaded, kind: ExerciseKind = .accessory, sets: Int = 3, reps: Int = 8,
        rpe: Double = 8, weight: Double? = nil, order: Int, to day: TrainingDay, in context: ModelContext
    ) -> (PlannedExercise, Exercise) {
        let exercise = Exercise()
        exercise.name = name
        exercise.kind = kind
        exercise.load = load
        context.insert(exercise)
        let planned = PlannedExercise()
        planned.exercise = exercise
        planned.sortOrder = order
        planned.plannedSets = sets
        planned.plannedReps = reps
        planned.targetRPE = rpe
        planned.plannedWeightManual = weight
        planned.day = day
        day.exercises.append(planned)
        context.insert(planned)
        return (planned, exercise)
    }

    @Test("Uniform sets fold into one run with the planned weight, in the day's order")
    func sr_f61f4c1f_ak_mhk7_uniformSets() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let fixture = makeDay(in: context)
        add("Row", sets: 4, reps: 8, weight: 70, order: 1, to: fixture.day, in: context)
        add("Curl", sets: 3, reps: 12, weight: 15, order: 0, to: fixture.day, in: context)

        let lines = TodaySessionPreview.lines(for: fixture.day, allMetrics: [], snapshots: [], increment: 2.5)
        #expect(lines.map(\.name) == ["Curl", "Row"])
        #expect(lines[1].groups.count == 1)
        #expect(lines[1].groups.first?.count == 4)
        #expect(lines[1].groups.first?.set.reps == 8)
        #expect(lines[1].weight == .kilograms(70))
    }

    @Test("A main lift shows the 1RM-derived suggestion of its first run")
    func sr_f61f4c1f_ak_mhk7_mainLiftSuggestion() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let fixture = makeDay(in: context)
        let (planned, squat) = add(
            "Squat", kind: .mainLift, sets: 4, reps: 5, rpe: 8, order: 0, to: fixture.day, in: context
        )
        planned.updateSetPlans([
            SetPlan(reps: 3, rpe: 9),
            SetPlan(reps: 5, rpe: 8), SetPlan(reps: 5, rpe: 8), SetPlan(reps: 5, rpe: 8)
        ])
        fixture.block.plannedOneRepMaxes = [squat.id: 200]

        let lines = TodaySessionPreview.lines(for: fixture.day, allMetrics: [squat], snapshots: [], increment: 2.5)
        let line = try #require(lines.first)
        #expect(line.groups.map(\.count) == [1, 3])
        let expected = WeightSuggestion.range(oneRM: 200, reps: 3, targetRPE: 9, increment: 2.5)?.mid
        #expect(expected != nil)
        #expect(line.weight == expected.map(TodaySessionPreview.Weight.kilograms))
    }

    @Test("A run whose later sets are planned lighter shows its first and its last set's weight")
    func sr_f61f4c1f_ak_y8g1_firstToLastWeight() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let fixture = makeDay(in: context)
        let (_, squat) = add(
            "Squat", kind: .mainLift, sets: 5, reps: 5, rpe: 8, order: 0, to: fixture.day, in: context
        )
        fixture.block.plannedOneRepMaxes = [squat.id: 100]

        let lines = TodaySessionPreview.lines(for: fixture.day, allMetrics: [squat], snapshots: [], increment: 2.5)
        let line = try #require(lines.first)
        #expect(line.groups.map(\.count) == [5])
        let first = WeightSuggestion.range(oneRM: 100, reps: 5, targetRPE: 8, increment: 2.5)?.mid
        let last = WeightSuggestion.range(oneRM: 100, reps: 5, targetRPE: 8, increment: 2.5, priorSets: 4)?.mid
        #expect(line.weight == first.map(TodaySessionPreview.Weight.kilograms))
        #expect(line.lastWeight == last)
        #expect(try #require(last) < (try #require(first)))

        // A single set has no last weight of its own.
        let single = makeDay(in: context)
        let (_, bench) = add("Bench", kind: .mainLift, sets: 1, reps: 5, rpe: 8, order: 0, to: single.day, in: context)
        single.block.plannedOneRepMaxes = [bench.id: 100]
        let alone = try #require(
            TodaySessionPreview.lines(for: single.day, allMetrics: [bench], snapshots: [], increment: 2.5).first
        )
        #expect(alone.lastWeight == nil)
    }

    @Test("Bodyweight plus shows the added weight, plain bodyweight shows bodyweight")
    func sr_f61f4c1f_ak_mhk7_bodyweightLoads() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let fixture = makeDay(in: context)
        add("Pull-Up", load: .bodyweightPlus, weight: 10, order: 0, to: fixture.day, in: context)
        add("Push-Up", load: .bodyweight, weight: 5, order: 1, to: fixture.day, in: context)

        let lines = TodaySessionPreview.lines(for: fixture.day, allMetrics: [], snapshots: [], increment: 2.5)
        #expect(lines.map(\.weight) == [.added(10), .bodyweight])
    }

    @Test("Without a planned weight: bodyweight plus reads as bodyweight, a loaded exercise has none")
    func sr_f61f4c1f_ak_mhk7_missingWeights() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let fixture = makeDay(in: context)
        add("Pull-Up", load: .bodyweightPlus, order: 0, to: fixture.day, in: context)
        add("Dip", load: .bodyweightPlus, weight: 0, order: 1, to: fixture.day, in: context)
        add("Face Pull", order: 2, to: fixture.day, in: context)

        let lines = TodaySessionPreview.lines(for: fixture.day, allMetrics: [], snapshots: [], increment: 2.5)
        #expect(lines.map(\.weight) == [.bodyweight, .bodyweight, nil])
    }

    /// Review L31: without any 1-rep max the weights stay "–", and the card says where to enter one.
    @Test("The card asks for a 1-rep max only while none is known and a loaded exercise has no weight")
    func sr_f61f4c1f_ak_j389_asksForOneRepMax() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let fixture = makeDay(in: context)
        let (_, squat) = add("Squat", kind: .mainLift, sets: 3, reps: 5, order: 0, to: fixture.day, in: context)
        add("Push-Up", load: .bodyweight, order: 1, to: fixture.day, in: context)
        var lines = TodaySessionPreview.lines(for: fixture.day, allMetrics: [squat], snapshots: [], increment: 2.5)
        #expect(TodaySessionPreview.asksForOneRepMax(day: fixture.day, lines: lines, snapshots: []))

        // An athlete's own 1-rep max, of any lift, ends it.
        let snapshot = StrengthSnapshot()
        snapshot.effectiveDate = .distantPast
        context.insert(snapshot)
        snapshot.oneRepMaxes = [UUID(): 100]
        #expect(!TodaySessionPreview.asksForOneRepMax(day: fixture.day, lines: lines, snapshots: [snapshot]))

        // So does one the block plans with.
        fixture.block.plannedOneRepMaxes = [squat.id: 180]
        lines = TodaySessionPreview.lines(for: fixture.day, allMetrics: [squat], snapshots: [], increment: 2.5)
        #expect(!TodaySessionPreview.asksForOneRepMax(day: fixture.day, lines: lines, snapshots: []))

        // A day of bodyweight work only, or a ride, never asks.
        fixture.block.plannedOneRepMaxes = [:]
        let bodyweightOnly = lines.filter { $0.weight == .bodyweight }
        #expect(!TodaySessionPreview.asksForOneRepMax(day: fixture.day, lines: bodyweightOnly, snapshots: []))
        fixture.day.sessionType = .cycling
        #expect(!TodaySessionPreview.asksForOneRepMax(day: fixture.day, lines: lines, snapshots: []))
    }

    @Test("Main lifts and their variations are marked as leading, accessories are not")
    func sr_f61f4c1f_ak_prsb_leadingExercises() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let fixture = makeDay(in: context)
        add("Bench Press", kind: .mainLift, sets: 4, reps: 5, order: 0, to: fixture.day, in: context)
        add("Close-Grip Bench", kind: .variation, order: 1, to: fixture.day, in: context)
        add("Face Pull", weight: 35, order: 2, to: fixture.day, in: context)

        let lines = TodaySessionPreview.lines(for: fixture.day, allMetrics: [], snapshots: [], increment: 2.5)
        #expect(lines.map(\.name) == ["Bench Press", "Close-Grip Bench", "Face Pull"])
        #expect(lines.map(\.isLeading) == [true, true, false])
    }

    @Test("Skipped exercises are left out; nothing is written to the day")
    func sr_f61f4c1f_ak_m3x2_skippedLeftOut() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let fixture = makeDay(in: context)
        let (skipped, _) = add("Dips", order: 0, to: fixture.day, in: context)
        skipped.status = .skipped
        add("Row", weight: 60, order: 1, to: fixture.day, in: context)

        let lines = TodaySessionPreview.lines(for: fixture.day, allMetrics: [], snapshots: [], increment: 2.5)
        #expect(lines.map(\.name) == ["Row"])
        #expect(fixture.day.exercises.allSatisfy { $0.sortedLoggedSets.isEmpty })
    }
}
