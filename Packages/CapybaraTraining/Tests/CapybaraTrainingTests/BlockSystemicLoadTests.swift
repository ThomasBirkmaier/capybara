import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #977: a block's systemic load per week and exercise for the block review's card and its
/// detail page.
@Suite("BlockSystemicLoad")
@MainActor
struct BlockSystemicLoadTests {

    private struct Store {
        var container: ModelContainer
        var profile: AthleteProfile
        var context: ModelContext { container.mainContext }
    }

    private func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile(); profile.name = "Alex"
        container.mainContext.insert(profile)
        return Store(container: container, profile: profile)
    }

    private func exercise(
        _ name: String, strain: Double, store: Store, kind: ExerciseKind = .accessory,
        target: SetTarget = .reps, loaded: SetLoad = .loaded
    ) -> Exercise {
        let metric = Exercise()
        metric.name = name
        metric.kind = kind
        metric.strainFactor = strain
        metric.target = target
        metric.load = loaded
        metric.muscleShares = [.quads: 1]
        metric.profile = store.profile
        store.context.insert(metric)
        return metric
    }

    private func makeBlock(_ store: Store, profile: AthleteProfile? = nil) -> TrainingBlock {
        let block = TrainingBlock(); block.profile = profile ?? store.profile
        store.context.insert(block)
        return block
    }

    private func cycle(
        _ store: Store, block: TrainingBlock, order: Int, deload: Bool? = nil
    ) -> TrainingCycle {
        let cycle = TrainingCycle()
        cycle.name = "W\(order + 1)"
        cycle.sortOrder = order
        cycle.isDeload = deload
        cycle.block = block
        store.context.insert(cycle)
        return cycle
    }

    private func day(
        _ store: Store, cycle: TrainingCycle, status: TrainingDayStatus = .completed,
        date: Date = Date(timeIntervalSince1970: 1_800_000_000), cycling: Bool = false
    ) -> TrainingDay {
        let day = TrainingDay()
        day.date = date
        day.status = status
        day.sessionType = cycling ? .cycling : .strength
        day.cycle = cycle
        store.context.insert(day)
        return day
    }

    @discardableResult
    private func slot(
        _ metric: Exercise, sets: Int, rpe: Double, day: TrainingDay, store: Store
    ) -> PlannedExercise {
        let slot = PlannedExercise()
        slot.exercise = metric
        slot.plannedSets = sets
        slot.plannedReps = 5
        slot.targetRPE = rpe
        slot.sortOrder = day.exercises.count
        slot.day = day
        store.context.insert(slot)
        return slot
    }

    private func log(
        _ slot: PlannedExercise, index: Int, rpe: Double?, weight: Double = 100,
        durationSeconds: Double? = nil, store: Store
    ) {
        let set = LoggedSet()
        set.setIndex = index
        set.reps = 5
        set.weight = weight
        set.rpe = rpe
        set.durationSeconds = durationSeconds
        set.completedAt = Date()
        set.exercise = slot
        store.context.insert(set)
    }

    /// A slot with `sets` planned at `rpe` and every set logged at `rpe`.
    @discardableResult
    private func done(
        _ metric: Exercise, sets: Int, rpe: Double, day: TrainingDay, store: Store
    ) -> PlannedExercise {
        let planned = slot(metric, sets: sets, rpe: rpe, day: day, store: store)
        for index in 0..<sets { log(planned, index: index, rpe: rpe, store: store) }
        return planned
    }

    private func close(_ lhs: Double?, _ rhs: Double) -> Bool {
        guard let lhs else { return false }
        return abs(lhs - rhs) < 1e-9
    }

    // MARK: - SR-ae538b Work out a block's systemic load per week and exercise

    @Test("A week's done load sums each hard set's load; easy sets add nothing")
    func sr_bd13f2ae538b_ak_mgcc_weekLoad() throws {
        let store = try makeStore()
        let squat = exercise("Squat", strain: 1, store: store, kind: .mainLift)
        let bench = exercise("Bench Press", strain: 0.6, store: store, kind: .mainLift)
        let raise = exercise("Lateral Raise", strain: 0.05, store: store)
        let block = makeBlock(store)
        let today = day(store, cycle: cycle(store, block: block, order: 0))
        done(squat, sets: 3, rpe: 8, day: today, store: store)
        done(bench, sets: 2, rpe: 9, day: today, store: store)
        done(raise, sets: 1, rpe: 6, day: today, store: store)

        let summary = try #require(BlockSystemicLoad.summary(
            of: block, blocks: [block], allMetrics: [squat, bench, raise], snapshots: []
        ))
        let week = try #require(summary.weeks.first)
        #expect(close(week.done, 3.12))
        #expect(close(week.doneByExercise[squat.id], 2.1))
        #expect(close(week.doneByExercise[bench.id], 1.02))
        #expect(week.doneByExercise[raise.id] == nil)
        _ = store.container
    }

    @Test("Done sets count like the hard sets: planned RPE, extra set, skipped, swapped, timed, open day")
    func sr_bd13f2ae538b_ak_sbf9_countingRules() throws {
        let store = try makeStore()
        let rows = exercise("Row", strain: 0.5, store: store)
        let planned = exercise("Pulldown", strain: 0.5, store: store)
        let performed = exercise("Pull-Up", strain: 1, store: store)
        let plank = exercise("Plank", strain: 0.15, store: store, target: .time, loaded: .bodyweight)
        let block = makeBlock(store)
        let week = cycle(store, block: block, order: 0)
        let today = day(store, cycle: week)

        let rowSlot = slot(rows, sets: 2, rpe: 8, day: today, store: store)
        log(rowSlot, index: 0, rpe: nil, store: store)              // planned 8: 0.35
        log(rowSlot, index: 1, rpe: 9, store: store)                // logged 9: 0.425
        log(rowSlot, index: 2, rpe: nil, store: store)              // extra, last row 8: 0.35
        log(rowSlot, index: 3, rpe: 10, weight: 0, store: store)    // skipped: nothing
        let swapped = slot(planned, sets: 1, rpe: 8, day: today, store: store)
        swapped.loggedExercise = performed
        log(swapped, index: 0, rpe: 8, store: store)                // Pull-Up 1.0 × 0.7
        let plankSlot = slot(plank, sets: 1, rpe: 9, day: today, store: store)
        log(plankSlot, index: 0, rpe: 9, weight: 0, durationSeconds: 60, store: store) // 0.1275
        let open = day(store, cycle: week, status: .planned)
        let running = slot(rows, sets: 1, rpe: 10, day: open, store: store)
        log(running, index: 0, rpe: 10, store: store)               // open day: nothing done

        let summary = try #require(BlockSystemicLoad.summary(
            of: block, blocks: [block], allMetrics: [rows, planned, performed, plank], snapshots: []
        ))
        let result = try #require(summary.weeks.first)
        #expect(close(result.doneByExercise[rows.id], 1.125))
        #expect(close(result.doneByExercise[performed.id], 0.7))
        #expect(result.doneByExercise[planned.id] == nil)
        #expect(close(result.doneByExercise[plank.id], 0.1275))
        #expect(close(result.done, 1.9525))
        // Planned: rows 2 × 0.35 and the open day's 0.5, the swapped slot for the pull-up (0.7),
        // the plank 0.1275.
        #expect(close(result.planned, 0.7 + 0.5 + 0.7 + 0.1275))
        _ = store.container
    }

    @Test("Planned load sums every strength day of the week, ride days add nothing")
    func sr_bd13f2ae538b_ak_jt8f_plannedLoad() throws {
        let store = try makeStore()
        let rows = exercise("Row", strain: 0.5, store: store)
        let block = makeBlock(store)
        let week = cycle(store, block: block, order: 0)
        done(rows, sets: 2, rpe: 8, day: day(store, cycle: week), store: store)
        slot(rows, sets: 3, rpe: 9, day: day(store, cycle: week, status: .skipped), store: store)
        slot(rows, sets: 1, rpe: 10, day: day(store, cycle: week, cycling: true), store: store)

        let summary = try #require(BlockSystemicLoad.summary(
            of: block, blocks: [block], allMetrics: [rows], snapshots: []
        ))
        let result = try #require(summary.weeks.first)
        #expect(close(result.planned, 2 * 0.35 + 3 * 0.425))
        #expect(close(result.done, 0.7))
        _ = store.container
    }

    /// Two trained weeks, a trained deload week and a week still ahead.
    private struct FourWeeks {
        let block: TrainingBlock
        let metrics: [Exercise]
        let rows: Exercise
        let squat: Exercise
    }

    private func fourWeeks(_ store: Store) -> FourWeeks {
        let rows = exercise("Row", strain: 0.5, store: store)
        let squat = exercise("Squat", strain: 1, store: store, kind: .mainLift)
        let block = makeBlock(store)
        done(rows, sets: 2, rpe: 8, day: day(store, cycle: cycle(store, block: block, order: 0)), store: store)
        let second = day(store, cycle: cycle(store, block: block, order: 1))
        done(rows, sets: 2, rpe: 8, day: second, store: store)
        done(squat, sets: 1, rpe: 8, day: second, store: store)
        let deload = cycle(store, block: block, order: 2, deload: true)
        done(rows, sets: 1, rpe: 7, day: day(store, cycle: deload), store: store)
        slot(rows, sets: 2, rpe: 8, day: day(store, cycle: cycle(store, block: block, order: 3), status: .planned),
             store: store)
        return FourWeeks(block: block, metrics: [rows, squat], rows: rows, squat: squat)
    }

    @Test("The load per training week leaves out the deload and the weeks not trained")
    func sr_bd13f2ae538b_ak_ct7k_perTrainingWeek() throws {
        let store = try makeStore()
        let setup = fourWeeks(store)
        let summary = try #require(BlockSystemicLoad.summary(
            of: setup.block, blocks: [setup.block], allMetrics: setup.metrics, snapshots: []
        ))
        #expect(close(summary.perWeek, (0.7 + 1.4) / 2))
        let rows = try #require(summary.exercises.first { $0.id == setup.rows.id })
        let squat = try #require(summary.exercises.first { $0.id == setup.squat.id })
        #expect(summary.exercises.first?.id == setup.rows.id)
        #expect(close(rows.load, 0.7))
        #expect(close(rows.hardSets, 2))
        #expect(close(rows.share, 1.4 / 2.1))
        #expect(close(squat.load, 0.35))
        #expect(close(squat.hardSets, 0.5))
        #expect(close(squat.share, 0.7 / 2.1))
        _ = store.container
    }

    @Test("A block trained only in a deload week takes that week")
    func sr_bd13f2ae538b_ak_kbn6_onlyDeloadTrained() throws {
        let store = try makeStore()
        let rows = exercise("Row", strain: 0.5, store: store)
        let block = makeBlock(store)
        done(rows, sets: 1, rpe: 8, day: day(store, cycle: cycle(store, block: block, order: 0, deload: true)),
             store: store)
        slot(rows, sets: 3, rpe: 8, day: day(store, cycle: cycle(store, block: block, order: 1), status: .planned),
             store: store)
        let summary = try #require(BlockSystemicLoad.summary(
            of: block, blocks: [block], allMetrics: [rows], snapshots: []
        ))
        #expect(close(summary.perWeek, 0.35))
        _ = store.container
    }

    @Test("A block with a plan but nothing done has no systemic load to show")
    func sr_bd13f2ae538b_ak_dxvz_nothingDone() throws {
        let store = try makeStore()
        let rows = exercise("Row", strain: 0.5, store: store)
        let raise = exercise("Lateral Raise", strain: 0.05, store: store)
        let block = makeBlock(store)
        slot(rows, sets: 3, rpe: 8, day: day(store, cycle: cycle(store, block: block, order: 0), status: .planned),
             store: store)
        #expect(BlockSystemicLoad.summary(of: block, blocks: [block], allMetrics: [rows], snapshots: []) == nil)
        // An easy set done is no hard set either.
        done(raise, sets: 1, rpe: 6, day: day(store, cycle: cycle(store, block: block, order: 1)), store: store)
        #expect(BlockSystemicLoad.summary(
            of: block, blocks: [block], allMetrics: [rows, raise], snapshots: []
        ) == nil)
        _ = store.container
    }

    // MARK: - SR-9b16a3 Show where a block's systemic load comes from

    @Test("The card names the three exercises with the most load and sums the rest")
    func sr_0b6dd19b16a3_ak_n3m8_leadingThree() throws {
        let store = try makeStore()
        let block = makeBlock(store)
        let today = day(store, cycle: cycle(store, block: block, order: 0))
        let metrics = [1.0, 0.8, 0.6, 0.4, 0.2].enumerated().map { index, strain in
            exercise("E\(index + 1)", strain: strain, store: store)
        }
        // Listed lightest first so the order comes from the load, not from the plan.
        for metric in metrics.reversed() { done(metric, sets: 1, rpe: 10, day: today, store: store) }

        let summary = try #require(BlockSystemicLoad.summary(
            of: block, blocks: [block], allMetrics: metrics, snapshots: []
        ))
        let breakdown = summary.breakdown(leading: 3)
        #expect(breakdown.leading.map(\.name) == ["E1", "E2", "E3"])
        #expect(close(breakdown.leading.first?.share, 1.0 / 3.0))
        #expect(close(breakdown.leading.first?.hardSets, 1))
        #expect(breakdown.restCount == 2)
        #expect(close(breakdown.restLoad, 0.6))
        #expect(close(breakdown.restShare, 0.2))
        #expect(close(breakdown.restHardSets, 2))
        let week = try #require(summary.weeks.first)
        let segments = summary.segments(of: week, for: breakdown.leading.map(\.id))
        #expect(close(segments.named.first, 1))
        #expect(close(segments.rest, 0.6))
        _ = store.container
    }

    private func oneWeekBlock(
        _ store: Store, rows: Exercise, sets: Int, rpe: Double, date: Date, profile: AthleteProfile? = nil
    ) -> TrainingBlock {
        let block = makeBlock(store, profile: profile)
        done(rows, sets: sets, rpe: rpe, day: day(store, cycle: cycle(store, block: block, order: 0), date: date),
             store: store)
        return block
    }

    @Test("The card compares with the athlete's previous block")
    func sr_0b6dd19b16a3_ak_qmm6_previousBlock() throws {
        let store = try makeStore()
        let rows = exercise("Row", strain: 0.5, store: store)
        let january = Date(timeIntervalSince1970: 1_767_600_000)
        let previous = oneWeekBlock(store, rows: rows, sets: 2, rpe: 8, date: january)
        let current = oneWeekBlock(store, rows: rows, sets: 3, rpe: 8, date: january.addingTimeInterval(28 * 86_400))
        let summary = try #require(BlockSystemicLoad.summary(
            of: current, blocks: [previous, current], allMetrics: [rows], snapshots: []
        ))
        #expect(close(summary.previousPerWeek, 0.7))
        #expect(close(summary.change, 0.5))
        _ = store.container
    }

    @Test("No comparison without an earlier block, with another athlete's, or one without RPE")
    func sr_0b6dd19b16a3_ak_y1yx_noComparison() throws {
        let store = try makeStore()
        let rows = exercise("Row", strain: 0.5, store: store)
        let january = Date(timeIntervalSince1970: 1_767_600_000)
        let later = january.addingTimeInterval(28 * 86_400)
        let current = oneWeekBlock(store, rows: rows, sets: 3, rpe: 8, date: later)
        let alone = try #require(BlockSystemicLoad.summary(
            of: current, blocks: [current], allMetrics: [rows], snapshots: []
        ))
        #expect(alone.previousPerWeek == nil)
        #expect(alone.change == nil)

        let anna = AthleteProfile(); anna.name = "Anna"
        store.context.insert(anna)
        let annas = oneWeekBlock(store, rows: rows, sets: 2, rpe: 8, date: january, profile: anna)
        let other = try #require(BlockSystemicLoad.summary(
            of: current, blocks: [annas, current], allMetrics: [rows], snapshots: []
        ))
        #expect(other.previousPerWeek == nil)

        // Imported history: neither a logged nor a planned RPE.
        let imported = oneWeekBlock(store, rows: rows, sets: 2, rpe: 0, date: january)
        for slot in imported.allDays.flatMap(\.sortedExercises) {
            for set in slot.sortedLoggedSets { set.rpe = nil }
        }
        let noRPE = try #require(BlockSystemicLoad.summary(
            of: current, blocks: [imported, current], allMetrics: [rows], snapshots: []
        ))
        #expect(noRPE.previousPerWeek == nil)
        _ = store.container
    }

    @Test("The card names the muscle groups with the most and the fewest hard sets, without no group")
    func sr_0b6dd19b16a3_ak_mdmm_muscleSpread() {
        let result = TonnageDistribution.Result(
            total: 15.5, strainTotal: 0,
            groups: [
                .init(group: .shoulders, tonnage: 13.8, share: 0.6),
                .init(group: .glutes, tonnage: 8.2, share: 0.3),
                .init(group: .core, tonnage: 1.2, share: 0.05),
                .init(group: nil, tonnage: 0.5, share: 0.05)
            ],
            exercises: [], links: []
        )
        let spread = BlockSystemicLoad.muscleSpread(result)
        #expect(spread?.most == .shoulders)
        #expect(close(spread?.mostHardSets, 13.8))
        #expect(spread?.fewest == .core)
        #expect(close(spread?.fewestHardSets, 1.2))
        #expect(BlockSystemicLoad.muscleSpread(.empty) == nil)
    }

    @Test("The detail page lists every week in block order with done, planned and the deload marked")
    func sr_0b6dd19b16a3_ak_kzbt_weeks() throws {
        let store = try makeStore()
        let setup = fourWeeks(store)
        let summary = try #require(BlockSystemicLoad.summary(
            of: setup.block, blocks: [setup.block], allMetrics: setup.metrics, snapshots: []
        ))
        #expect(summary.weeks.map(\.name) == ["W1", "W2", "W3", "W4"])
        #expect(summary.weeks.map(\.isDeload) == [false, false, true, false])
        #expect(summary.weeks.map(\.isTrained) == [true, true, true, false])
        #expect(close(summary.weeks[1].done, 1.4))
        #expect(close(summary.weeks[1].planned, 1.4))
        #expect(close(summary.weeks[2].done, 0.25))
        #expect(close(summary.weeks[3].done, 0))
        #expect(close(summary.weeks[3].planned, 0.7))
        _ = store.container
    }
}
