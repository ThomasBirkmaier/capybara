import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The all-time per-exercise history engine (issue #431): one point per calendar day across every
/// block, the chart selection, the header summary, the tracked-1RM step line and the axis helpers.
@Suite("ExerciseHistory")
@MainActor
struct ExerciseHistoryTests {

    // MARK: - Fixtures

    private struct Store {
        var container: ModelContainer
        var profile: AthleteProfile
        var context: ModelContext { container.mainContext }
    }

    private func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile(); profile.name = "Lifter"
        container.mainContext.insert(profile)
        return Store(container: container, profile: profile)
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    /// Noon UTC of the `n`th day after the epoch.
    private func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: Double(day) * 86_400 + 12 * 3_600)
    }

    private func makeExercise(
        _ name: String, store: Store, kind: ExerciseKind = .accessory,
        target: SetTarget = .reps, loaded: SetLoad = .loaded
    ) -> Exercise {
        let metric = Exercise()
        metric.name = name
        metric.kind = kind
        metric.target = target
        metric.load = loaded
        metric.profile = store.profile
        store.context.insert(metric)
        return metric
    }

    private func makeBlock(
        _ store: Store, closed: Bool? = nil, archived: Bool = false
    ) -> TrainingBlock {
        let block = TrainingBlock(); block.profile = store.profile
        block.isClosed = closed
        block.isArchived = archived
        store.context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; cycle.isRoot = true
        store.context.insert(cycle)
        return block
    }

    private func makeDay(
        _ store: Store, block: TrainingBlock, day: Int, status: TrainingDayStatus = .completed
    ) -> TrainingDay {
        let trainingDay = TrainingDay()
        trainingDay.date = date(day)
        trainingDay.cycle = block.sortedCycles.first
        trainingDay.status = status
        store.context.insert(trainingDay)
        return trainingDay
    }

    @discardableResult
    private func plan(
        _ metric: Exercise, day: TrainingDay, store: Store, substitute: Exercise? = nil
    ) -> PlannedExercise {
        let slot = PlannedExercise()
        slot.exercise = metric
        slot.loggedExercise = substitute
        slot.plannedSets = 3
        slot.plannedReps = 5
        slot.sortOrder = day.exercises.count
        slot.day = day
        store.context.insert(slot)
        return slot
    }

    @discardableResult
    private func logSet(
        _ slot: PlannedExercise, index: Int, reps: Int = 0, weight: Double = 0,
        rpe: Double? = nil, durationSeconds: Double? = nil, completedAt: Date, store: Store
    ) -> LoggedSet {
        let set = LoggedSet()
        set.setIndex = index
        set.reps = reps
        set.weight = weight
        set.rpe = rpe
        set.durationSeconds = durationSeconds
        set.completedAt = completedAt
        set.exercise = slot
        store.context.insert(set)
        return set
    }

    private func snapshot(
        _ store: Store, day: Int, values: [UUID: Double], sources: [UUID: OneRMSource] = [:]
    ) -> StrengthSnapshot {
        let snapshot = StrengthSnapshot()
        snapshot.effectiveDate = date(day)
        snapshot.oneRepMaxes = values
        snapshot.oneRMSources = sources
        snapshot.profile = store.profile
        store.context.insert(snapshot)
        return snapshot
    }

    private func points(
        _ exercise: Exercise, metrics: [Exercise]? = nil, snapshots: [StrengthSnapshot] = []
    ) -> [ExerciseHistory.Point] {
        ExerciseHistory.points(
            for: exercise, allMetrics: metrics ?? [exercise], snapshots: snapshots,
            increment: 2.5, oneRMIncrement: 0.5, calendar: calendar
        )
    }

    /// One completed day with one slot and one performed set — the common shape.
    @discardableResult
    private func logOneSet(
        _ exercise: Exercise, block: TrainingBlock, day: Int, reps: Int, weight: Double,
        rpe: Double? = nil, store: Store
    ) -> PlannedExercise {
        let trainingDay = makeDay(store, block: block, day: day)
        let slot = plan(exercise, day: trainingDay, store: store)
        logSet(slot, index: 0, reps: reps, weight: weight, rpe: rpe, completedAt: date(day), store: store)
        return slot
    }

    // MARK: - Points: which days count

    @Test("nothing logged → no points; planned and skipped days with sets contribute nothing")
    func sr_d458985e_ak_vq6s_onlyCompletedDaysCount() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", store: store)
        let block = makeBlock(store)
        #expect(points(bench).isEmpty)

        for (offset, status) in [TrainingDayStatus.planned, .skipped].enumerated() {
            let day = makeDay(store, block: block, day: 10 + offset, status: status)
            let slot = plan(bench, day: day, store: store)
            logSet(slot, index: 0, reps: 5, weight: 80, completedAt: day.date, store: store)
        }
        #expect(points(bench).isEmpty)
    }

    @Test("history spans closed and archived blocks, ascending by date")
    func sr_d458985e_ak_vq6s_spansAllBlocks() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", store: store)
        let closed = makeBlock(store, closed: true)
        let archived = makeBlock(store, archived: true)
        logOneSet(bench, block: archived, day: 30, reps: 5, weight: 90, store: store)
        logOneSet(bench, block: closed, day: 10, reps: 5, weight: 80, store: store)

        let result = points(bench)
        #expect(result.map(\.topWeight) == [80, 90])
        #expect(result.map(\.date) == [calendar.startOfDay(for: date(10)), calendar.startOfDay(for: date(30))])
    }

    @Test("a substituted slot counts for the performed exercise only")
    func sr_d458985e_ak_vq6s_substitutionCountsForPerformed() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", store: store)
        let incline = makeExercise("Incline", store: store)
        let block = makeBlock(store)
        let day = makeDay(store, block: block, day: 10)
        let slot = plan(bench, day: day, store: store, substitute: incline)
        logSet(slot, index: 0, reps: 5, weight: 70, completedAt: day.date, store: store)

        #expect(points(bench).isEmpty)
        #expect(points(incline).map(\.topWeight) == [70])
    }

    @Test("two slots on one day, and same-date days of different blocks, pool into one point")
    func sr_d458985e_ak_cmfv_poolsByCalendarDay() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", store: store)
        let blockA = makeBlock(store)
        let blockB = makeBlock(store)
        let dayA = makeDay(store, block: blockA, day: 10)
        let first = plan(bench, day: dayA, store: store)
        let second = plan(bench, day: dayA, store: store)
        logSet(first, index: 0, reps: 5, weight: 80, completedAt: dayA.date, store: store)
        logSet(second, index: 0, reps: 5, weight: 85, completedAt: dayA.date, store: store)
        #expect(points(bench).count == 1)
        #expect(points(bench).first?.topWeight == 85)

        let dayB = makeDay(store, block: blockB, day: 10)
        let third = plan(bench, day: dayB, store: store)
        logSet(third, index: 0, reps: 3, weight: 90, completedAt: dayB.date, store: store)
        let result = points(bench)
        #expect(result.count == 1)
        #expect(Set(result.first?.dayIDs ?? []) == Set([dayA.id, dayB.id]))
        #expect(result.first?.topWeight == 90)
    }

    // MARK: - Points: values

    @Test("top set is the first at the heaviest weight with its reps/RPE (issue #504); last set RPE; weight 0 ignored")
    func sr_d458985e_ak_frx8_topSet() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", store: store)
        let block = makeBlock(store)
        let day = makeDay(store, block: block, day: 10)
        let slot = plan(bench, day: day, store: store)
        logSet(slot, index: 0, reps: 8, weight: 80, rpe: 7, completedAt: day.date, store: store)
        logSet(slot, index: 1, reps: 5, weight: 100, rpe: 8, completedAt: day.date, store: store)
        logSet(slot, index: 2, reps: 3, weight: 100, rpe: 9, completedAt: day.date, store: store)
        logSet(slot, index: 3, reps: 12, weight: 0, rpe: 10, completedAt: day.date, store: store)

        let point = try #require(points(bench).first)
        #expect(point.topWeight == 100)
        #expect(point.topReps == 5)
        #expect(point.firstWorkingSetRPE == 8)
        #expect(point.lastSetRPE == 9) // the weight-0 set at index 3 was skipped, not performed
    }

    @Test("bestWeightToDate is the running maximum")
    func sr_d458985e_ak_frx8_bestWeightToDate() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", store: store)
        let block = makeBlock(store)
        logOneSet(bench, block: block, day: 10, reps: 5, weight: 100, store: store)
        logOneSet(bench, block: block, day: 11, reps: 5, weight: 95, store: store)
        logOneSet(bench, block: block, day: 12, reps: 5, weight: 105, store: store)

        #expect(points(bench).map(\.bestWeightToDate) == [100, 100, 105])
    }

    @Test("estimatedOneRM is the max over reliable rated sets (a lighter, easier set can win); no RPE → nil")
    func sr_d458985e_ak_frx8_estimatedOneRM() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", store: store)
        let block = makeBlock(store)
        let day = makeDay(store, block: block, day: 10)
        let slot = plan(bench, day: day, store: store)
        logSet(slot, index: 0, reps: 5, weight: 100, rpe: 10, completedAt: day.date, store: store)
        logSet(slot, index: 1, reps: 5, weight: 95, rpe: 7, completedAt: day.date, store: store)
        // Issue #503: neither of these may feed the estimate, though both imply more on paper.
        logSet(slot, index: 2, reps: 5, weight: 95, rpe: 6, completedAt: day.date, store: store)
        logSet(slot, index: 3, reps: 12, weight: 80, rpe: 9, completedAt: day.date, store: store)
        logOneSet(bench, block: block, day: 11, reps: 5, weight: 100, store: store)

        let heavy = try #require(OneRepMax.estimated(weight: 100, reps: 5, rpe: 10))
        let light = try #require(OneRepMax.estimated(weight: 95, reps: 5, rpe: 7))
        #expect(light > heavy) // sanity: the lighter set really does imply more
        let result = points(bench)
        #expect(result.first?.estimatedOneRM == light)
        #expect(result.last?.estimatedOneRM == nil)
    }

    @Test("bodyweight reps → maxReps only; .time → longestHold only")
    func sr_d458985e_ak_zkrq_nonLoadedAxes() throws {
        let store = try makeStore()
        let pullUp = makeExercise("Pull-up", store: store, loaded: .bodyweight)
        let plank = makeExercise("Plank", store: store, target: .time, loaded: .bodyweight)
        let block = makeBlock(store)
        let day = makeDay(store, block: block, day: 10)
        let pullSlot = plan(pullUp, day: day, store: store)
        logSet(pullSlot, index: 0, reps: 8, rpe: 8, completedAt: day.date, store: store)
        logSet(pullSlot, index: 1, reps: 10, rpe: 9, completedAt: day.date, store: store)
        let plankSlot = plan(plank, day: day, store: store)
        logSet(plankSlot, index: 0, durationSeconds: 30, completedAt: day.date, store: store)
        logSet(plankSlot, index: 1, durationSeconds: 45, completedAt: day.date, store: store)

        let pull = try #require(points(pullUp).first)
        #expect(pull.maxReps == 10)
        #expect(pull.topWeight == nil)
        #expect(pull.estimatedOneRM == nil)
        #expect(!pull.isRecord)
        let hold = try #require(points(plank).first)
        #expect(hold.longestHold == 45)
        #expect(hold.maxReps == nil)
    }

    @Test("bodyweight + weight → the top set by added weight, then reps, next to the most reps (review 53)")
    func sr_d458985e_ak_zkrq_addedWeightAxis() throws {
        let store = try makeStore()
        let pullUp = makeExercise("Weighted pull-up", store: store, loaded: .bodyweightPlus)
        let block = makeBlock(store)
        let early = makeDay(store, block: block, day: 10)
        let earlySlot = plan(pullUp, day: early, store: store)
        logSet(earlySlot, index: 0, reps: 8, weight: 5, rpe: 8, completedAt: early.date, store: store)
        logSet(earlySlot, index: 1, reps: 10, weight: 0, rpe: 8, completedAt: early.date, store: store)
        let late = makeDay(store, block: block, day: 40)
        let lateSlot = plan(pullUp, day: late, store: store)
        logSet(lateSlot, index: 0, reps: 4, weight: 20, rpe: 9, completedAt: late.date, store: store)
        logSet(lateSlot, index: 1, reps: 5, weight: 20, rpe: 9, completedAt: late.date, store: store)
        let bodyweightOnly = makeDay(store, block: block, day: 50)
        let plainSlot = plan(pullUp, day: bodyweightOnly, store: store)
        logSet(plainSlot, index: 0, reps: 12, weight: 0, completedAt: bodyweightOnly.date, store: store)

        let result = points(pullUp)
        #expect(result.map(\.topAddedWeight) == [5, 20, nil])
        #expect(result.map(\.topReps) == [8, 5, nil])
        #expect(result.map(\.maxReps) == [10, 5, 12])
        #expect(result.allSatisfy { $0.topWeight == nil && $0.estimatedOneRM == nil })
        #expect(ExerciseHistory.charts(for: pullUp, points: result) == [.addedWeight, .maxReps])
        #expect(ExerciseHistory.charts(for: pullUp, points: [result[2]]) == [.maxReps])
    }

    // MARK: - Records

    @Test("isRecord is true for a main lift beating the snapshot; false for accessory, variation, no snapshot")
    func sr_d458985e_ak_yw1g_recordPerKind() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let curls = makeExercise("Curls", store: store)
        let highBar = makeExercise("High-Bar", store: store, kind: .variation)
        highBar.oneRMBaseExerciseId = squat.id
        highBar.oneRMFactor = 0.9
        let metrics = [squat, curls, highBar]
        let base = snapshot(store, day: 0, values: [squat.id: 100])
        let block = makeBlock(store)
        for exercise in metrics {
            logOneSet(exercise, block: block, day: 100, reps: 5, weight: 110, rpe: 8, store: store)
        }

        #expect(points(squat, metrics: metrics, snapshots: [base]).first?.isRecord == true)
        #expect(points(curls, metrics: metrics, snapshots: [base]).first?.isRecord == false)
        #expect(points(highBar, metrics: metrics, snapshots: [base]).first?.isRecord == false)
        #expect(points(squat, metrics: metrics, snapshots: []).first?.isRecord == false)
    }

    @Test("the record baseline is the one 1RM timeline across blocks")
    func sr_d458985e_ak_yw1g_crossBlockBaseline() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let base = snapshot(store, day: 0, values: [squat.id: 100])
        let blockA = makeBlock(store)
        let blockB = makeBlock(store)
        logOneSet(squat, block: blockA, day: 100, reps: 5, weight: 110, rpe: 8, store: store)
        // Block A's record was adopted as a projection the same day.
        let adopted = try #require(OneRepMax.estimated(weight: 110, reps: 5, rpe: 8))
        let projected = snapshot(
            store, day: 100, values: [squat.id: adopted], sources: [squat.id: .projected]
        )
        logOneSet(squat, block: blockB, day: 200, reps: 5, weight: 110, rpe: 8, store: store)
        logOneSet(squat, block: blockB, day: 300, reps: 5, weight: 115, rpe: 8, store: store)

        let result = points(squat, snapshots: [base, projected])
        #expect(result.map(\.isRecord) == [true, false, true])
    }

    // MARK: - Charts

    @Test("charts per axis")
    func sr_d458985e_ak_zkrq_chartsPerAxis() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let curls = makeExercise("Curls", store: store)
        let pullUp = makeExercise("Pull-up", store: store, loaded: .bodyweight)
        let plank = makeExercise("Plank", store: store, target: .time, loaded: .bodyweight)
        let unrated = [ExerciseHistory.Point(date: date(1), dayIDs: [], topWeight: 80)]
        let rated = [ExerciseHistory.Point(date: date(1), dayIDs: [], topWeight: 80, estimatedOneRM: 100)]

        #expect(ExerciseHistory.charts(for: squat, points: unrated) == [.loggedMax, .estimatedOneRM])
        #expect(ExerciseHistory.charts(for: curls, points: unrated) == [.loggedMax])
        #expect(ExerciseHistory.charts(for: curls, points: rated) == [.loggedMax, .estimatedOneRM])
        #expect(ExerciseHistory.charts(for: pullUp, points: unrated) == [.maxReps])
        #expect(ExerciseHistory.charts(for: plank, points: unrated) == [.longestHold])
    }

    // MARK: - Summary

    @Test("best lift ties go to more reps then the earlier date; best estimate ties to the earlier date")
    func sr_d458985e_ak_b06j_summaryTies() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", store: store)
        let pts = [
            ExerciseHistory.Point(date: date(3), dayIDs: [], topWeight: 100, topReps: 5, estimatedOneRM: 120),
            ExerciseHistory.Point(date: date(2), dayIDs: [], topWeight: 100, topReps: 3, estimatedOneRM: 120),
            ExerciseHistory.Point(date: date(1), dayIDs: [], topWeight: 100, topReps: 5, estimatedOneRM: 110),
            ExerciseHistory.Point(date: date(0), dayIDs: [], topWeight: 90, topReps: 8)
        ]
        let summary = ExerciseHistory.summary(of: pts, exercise: bench, allMetrics: [bench], snapshots: [])
        #expect(summary.bestLift == ExerciseHistory.BestLift(weight: 100, reps: 5, date: date(1)))
        #expect(summary.bestEstimate == ExerciseHistory.BestEstimate(value: 120, date: date(2)))
    }

    @Test("tracked 1RM only for a main lift, with its source passed through")
    func sr_d458985e_ak_yw1g_summaryTracked() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let curls = makeExercise("Curls", store: store)
        let current = snapshot(
            store, day: 0, values: [squat.id: 140, curls.id: 50], sources: [squat.id: .projected]
        )
        let metrics = [squat, curls]

        let main = ExerciseHistory.summary(
            of: [], exercise: squat, allMetrics: metrics, snapshots: [current], now: date(10)
        )
        #expect(main.trackedOneRM == 140)
        #expect(main.trackedSource == .projected)
        let accessory = ExerciseHistory.summary(
            of: [], exercise: curls, allMetrics: metrics, snapshots: [current], now: date(10)
        )
        #expect(accessory.trackedOneRM == nil)
        #expect(accessory.trackedSource == nil)
    }

    // MARK: - Tracked steps

    @Test("trackedSteps carries the value in at the start, keeps in-range changes and extends to the end")
    func sr_d458985e_ak_yw1g_trackedStepsShape() {
        let changes = [
            OneRepMax.OneRepMaxChange(date: date(0), kilograms: 100, source: .entered),
            OneRepMax.OneRepMaxChange(date: date(15), kilograms: 110, source: .projected),
            OneRepMax.OneRepMaxChange(date: date(50), kilograms: 120, source: .entered)
        ]
        let steps = ExerciseHistory.trackedSteps(changes, in: date(10)...date(30))
        #expect(steps == [
            ExerciseHistory.TrackedStep(date: date(10), kilograms: 100, source: .entered, isChange: false),
            ExerciseHistory.TrackedStep(date: date(15), kilograms: 110, source: .projected, isChange: true),
            ExerciseHistory.TrackedStep(date: date(30), kilograms: 110, source: .projected, isChange: false)
        ])
    }

    @Test("trackedSteps starts at the first change when none precedes the range; empty → []")
    func sr_d458985e_ak_yw1g_trackedStepsEdges() {
        let changes = [OneRepMax.OneRepMaxChange(date: date(15), kilograms: 110, source: .entered)]
        let steps = ExerciseHistory.trackedSteps(changes, in: date(10)...date(30))
        #expect(steps.map(\.date) == [date(15), date(30)])
        #expect(steps.map(\.isChange) == [true, false])
        #expect(ExerciseHistory.trackedSteps([], in: date(10)...date(30)).isEmpty)
    }

    // MARK: - Axis helpers

    @Test("dateDomain: empty → nil, single date ±1 day, otherwise 3% padding with a one-day floor")
    func sr_d458985e_ak_b06j_dateDomain() throws {
        #expect(ExerciseHistory.dateDomain(dates: []) == nil)

        let single = try #require(ExerciseHistory.dateDomain(dates: [date(5)]))
        #expect(single.lowerBound == date(4))
        #expect(single.upperBound == date(6))

        let short = try #require(ExerciseHistory.dateDomain(dates: [date(5), date(6)]))
        #expect(short.lowerBound == date(4))
        #expect(short.upperBound == date(7))

        let long = try #require(ExerciseHistory.dateDomain(dates: [date(0), date(1_000)]))
        // 3% of a 1000-day span = 30 days (tolerance for floating-point multiplication).
        #expect(abs(date(0).timeIntervalSince(long.lowerBound) - 30 * 86_400) < 1)
        #expect(abs(long.upperBound.timeIntervalSince(date(1_000)) - 30 * 86_400) < 1)
    }

    @Test("a range padded past a single logged day still yields a drawable tracked line")
    func sr_d458985e_ak_yw1g_trackedStepsDegenerateRange() {
        let changes = [OneRepMax.OneRepMaxChange(date: date(0), kilograms: 100, source: .entered)]
        let single = ExerciseHistory.trackedSteps(changes, in: date(10)...date(10))
        #expect(single.count == 1)
        let padded = ExerciseHistory.trackedSteps(changes, in: date(10)...date(11))
        #expect(padded.count == 2)
        #expect(padded.map(\.kilograms) == [100, 100])
    }

    @Test("best lift reps are nil when the top set has none")
    func sr_d458985e_ak_frx8_bestLiftWithoutReps() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", store: store)
        let pts = [ExerciseHistory.Point(date: date(1), dayIDs: [], topWeight: 100)]
        let summary = ExerciseHistory.summary(of: pts, exercise: bench, allMetrics: [bench], snapshots: [])
        #expect(summary.bestLift == ExerciseHistory.BestLift(weight: 100, reps: nil, date: date(1)))
    }

    @Test("hasHistory needs a completed day with a performed set")
    func sr_d458985e_ak_vq6s_hasHistory() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", store: store)
        let block = makeBlock(store)
        #expect(!ExerciseHistory.hasHistory(for: bench))
        let planned = makeDay(store, block: block, day: 5, status: .planned)
        let slot = plan(bench, day: planned, store: store)
        logSet(slot, index: 0, reps: 5, weight: 80, completedAt: date(5), store: store)
        #expect(!ExerciseHistory.hasHistory(for: bench))
        logOneSet(bench, block: block, day: 6, reps: 5, weight: 80, store: store)
        #expect(ExerciseHistory.hasHistory(for: bench))
    }

    @Test("nearest picks the closest point in time; empty → nil")
    func sr_d458985e_ak_b06j_nearest() {
        let pts = [
            ExerciseHistory.Point(date: date(0), dayIDs: []),
            ExerciseHistory.Point(date: date(10), dayIDs: [])
        ]
        #expect(ExerciseHistory.nearest(to: date(3), in: pts, calendar: calendar)?.date == date(0))
        #expect(ExerciseHistory.nearest(to: date(8), in: pts, calendar: calendar)?.date == date(10))
        #expect(ExerciseHistory.nearest(to: date(8), in: [], calendar: calendar) == nil)
    }

    @Test("newBests lists the days that raised the best top set, not the first one")
    func sr_d458985e_ak_yw1g_newBests() {
        let pts = [
            ExerciseHistory.Point(date: date(0), dayIDs: [], bestWeightToDate: 80),
            ExerciseHistory.Point(date: date(5), dayIDs: [], bestWeightToDate: 80),
            ExerciseHistory.Point(date: date(9), dayIDs: []),
            ExerciseHistory.Point(date: date(12), dayIDs: [], bestWeightToDate: 85),
            ExerciseHistory.Point(date: date(20), dayIDs: [], bestWeightToDate: 90)
        ]
        #expect(ExerciseHistory.newBests(in: pts).map(\.date) == [date(12), date(20)])
        #expect(ExerciseHistory.newBests(in: []).isEmpty)
    }
}
