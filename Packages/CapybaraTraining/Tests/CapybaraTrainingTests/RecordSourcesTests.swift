import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #702: a pass over many blocks reads a lift's history for its running estimate once, and
/// gets the same points as asking block by block.
@Suite("Record sources")
@MainActor
struct RecordSourcesTests {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    /// Noon UTC of the `n`th day after the epoch.
    private func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: Double(day) * 86_400 + 12 * 3_600)
    }

    private struct Store {
        var container: ModelContainer
        var profile: AthleteProfile
        var blocks: [TrainingBlock]
        var lift: Exercise
        var snapshots: [StrengthSnapshot]
    }

    /// Two blocks of a bench press; in each, three completed days with one triple at RPE 8, the
    /// weight rising from day to day. One 1RM entered before the first block, one between them.
    private func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"
        context.insert(profile)
        let lift = Exercise(); lift.name = "Bench Press"; lift.kind = .mainLift; lift.profile = profile
        lift.load = .loaded
        context.insert(lift)

        var blocks: [TrainingBlock] = []
        for blockIndex in 0..<2 {
            let block = TrainingBlock(); block.profile = profile
            context.insert(block)
            let cycle = TrainingCycle(); cycle.block = block; cycle.isRoot = true
            context.insert(cycle)
            for dayIndex in 0..<3 {
                let when = date(blockIndex * 28 + dayIndex * 4)
                let day = TrainingDay()
                day.date = when
                day.sortOrder = dayIndex
                day.cycle = cycle
                day.status = .completed
                context.insert(day)
                let slot = PlannedExercise()
                slot.exercise = lift
                slot.plannedSets = 1
                slot.plannedReps = 3
                slot.targetRPE = 8
                slot.day = day
                context.insert(slot)
                let set = LoggedSet()
                set.setIndex = 0
                set.weight = 80 + Double(blockIndex * 3 + dayIndex) * 2.5
                set.reps = 3
                set.rpe = 8
                set.completedAt = when
                set.exercise = slot
                context.insert(set)
            }
            blocks.append(block)
        }

        let snapshots = [(-10, 90.0), (20, 95.0)].map { offset, oneRM -> StrengthSnapshot in
            let snapshot = StrengthSnapshot()
            snapshot.effectiveDate = date(offset)
            snapshot.oneRepMaxes = [lift.id: oneRM]
            snapshot.profile = profile
            context.insert(snapshot)
            return snapshot
        }
        return Store(container: container, profile: profile, blocks: blocks, lift: lift, snapshots: snapshots)
    }

    @Test("A lift's estimate is read once, however often it is asked for")
    func sr_cb9bc84b_ak_d527_estimateIsReadOnce() throws {
        let store = try makeStore()
        let sources = RecordSources(snapshots: store.snapshots, calendar: calendar)

        let first = sources.estimate(for: store.lift)
        let second = sources.estimate(for: store.lift)

        #expect(first == LiftProgression.recordHistory(for: store.lift, calendar: calendar))
        #expect(first.states.count == 6)
        #expect(second == first)
        #expect(sources.readCount == 1)
    }

    @Test("Blocks asked with shared sources give the points of asking each on its own")
    func sr_cb9bc84b_ak_d527_blocksShareSources() throws {
        let store = try makeStore()
        let sources = RecordSources(snapshots: store.snapshots, calendar: calendar)

        for block in store.blocks {
            let shared = LiftProgression.points(
                in: block, exerciseID: store.lift.id, allMetrics: [store.lift], sources: sources
            )
            let alone = LiftProgression.points(
                in: block, exerciseID: store.lift.id, allMetrics: [store.lift],
                snapshots: store.snapshots, calendar: calendar
            )
            #expect(shared == alone)
            #expect(shared.count == 3)
            #expect(shared.contains { $0.estimatedOneRM != nil })
        }
        #expect(sources.readCount == 1)
    }

    @Test("The history with shared sources is the history asked on its own")
    func sr_cb9bc84b_ak_d527_historySharesSources() throws {
        let store = try makeStore()
        let sources = RecordSources(snapshots: store.snapshots, calendar: calendar)

        let shared = ExerciseHistory.points(for: store.lift, allMetrics: [store.lift], sources: sources)
        let alone = ExerciseHistory.points(
            for: store.lift, allMetrics: [store.lift], snapshots: store.snapshots, calendar: calendar
        )

        #expect(shared == alone)
        #expect(shared.count == 6)
        #expect(sources.readCount == 1)
    }

    /// Code review 66: the export's weekly series and the trend samples read only the estimated
    /// 1RMs, so they skip the record test and never read a lift's record history, with the same
    /// numbers.
    @Test("Without the record test no history is read and the estimates stay the same")
    func sr_cb9bc84b_ak_d527_withoutRecordTestNothingIsRead() throws {
        let store = try makeStore()
        let tested = RecordSources(snapshots: store.snapshots, calendar: calendar)
        let untested = RecordSources(snapshots: store.snapshots, calendar: calendar, testsRecords: false)

        var anyRecord = false
        for block in store.blocks {
            let full = LiftProgression.points(
                in: block, exerciseID: store.lift.id, allMetrics: [store.lift], sources: tested
            )
            let light = LiftProgression.points(
                in: block, exerciseID: store.lift.id, allMetrics: [store.lift], sources: untested
            )
            anyRecord = anyRecord || full.contains { $0.isRecord }
            #expect(light.map(\.estimatedOneRM) == full.map(\.estimatedOneRM))
            #expect(light.map(\.firstWorkingSetRPE) == full.map(\.firstWorkingSetRPE))
            #expect(!light.contains { $0.isRecord })
        }
        let history = ExerciseHistory.points(for: store.lift, allMetrics: [store.lift], sources: untested)
        let fullHistory = ExerciseHistory.points(for: store.lift, allMetrics: [store.lift], sources: tested)
        #expect(history.map(\.estimatedOneRM) == fullHistory.map(\.estimatedOneRM))
        #expect(anyRecord)
        #expect(untested.readCount == 0)
    }
}
