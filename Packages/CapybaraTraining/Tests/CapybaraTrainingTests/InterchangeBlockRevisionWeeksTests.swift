import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Shortening the running block by a revision (issue #855): weeks it empties or names under
/// `removeWeeks` go, the weeks after them move up. One block from Monday 2026-11-23 (+01:00) with
/// five weeks of two strength days each (Monday and Wednesday): W1 (its Monday trained, with one
/// logged set), W2, W3, W4 and "Deload" (marked as deload). Today is Tuesday 2026-11-24 unless a
/// test says otherwise.
@Suite("InterchangeBlockRevision – removing weeks")
@MainActor
struct InterchangeBlockRevisionWeeksTests {

    static let calendar = InterchangeWeekPlanTests.calendar

    nonisolated static func date(_ day: Int, hour: Int = 0) -> Date {
        InterchangeWeekPlanTests.date(day, hour: hour)
    }

    private struct Graph {
        let container: ModelContainer
        let profile: AthleteProfile
        let block: TrainingBlock
        /// W1, W2, W3, W4, Deload.
        let weeks: [TrainingCycle]
        /// Per week its Monday and Wednesday.
        let days: [[TrainingDay]]
        let squat: Exercise
        var context: ModelContext { container.mainContext }

        func validate(
            _ plan: InterchangeBlockRevision, now: Date = InterchangeBlockRevisionWeeksTests.date(1),
            running: Set<UUID> = []
        ) throws -> InterchangeBlockRevisionValidation {
            let inputs = try InterchangeBlockRevisionImporter.inputs(for: profile, context: context)
            return InterchangeBlockRevisionValidator.validate(
                plan, state: inputs.state, library: inputs.library, runningDayIDs: running, now: now,
                calendar: InterchangeBlockRevisionWeeksTests.calendar
            )
        }

        func revision(
            _ days: [InterchangeBlockRevision.Day], removeWeeks: [TrainingCycle]? = nil
        ) -> InterchangeBlockRevision {
            InterchangeBlockRevision(
                format: InterchangePlan.formatIdentifier, formatVersion: InterchangePlan.currentFormatVersion,
                kind: InterchangeBlockRevision.kind, createdAt: nil, createdBy: "Claude", basedOnExportAt: nil,
                athleteId: nil, blockId: block.id, note: "Five weeks instead of six.", newExercises: nil,
                rideTemplates: nil, exerciseAdjustments: nil, newWeeks: nil,
                removeWeeks: removeWeeks?.map(\.id.uuidString), days: days
            )
        }

        func apply(
            _ validated: InterchangeValidatedBlockRevision, now: Date = InterchangeBlockRevisionWeeksTests.date(1)
        ) throws -> InterchangeBlockRevisionImporter.Applied {
            try InterchangeBlockRevisionImporter.apply(
                validated, profileID: profile.id, container: container, now: now,
                calendar: InterchangeBlockRevisionWeeksTests.calendar
            )
        }

        /// The block as a fresh context reads it, after the importer saved in its own.
        func reloadedBlock() throws -> TrainingBlock {
            let blocks = try ModelContext(container).fetch(FetchDescriptor<TrainingBlock>())
            guard let block = blocks.first(where: { $0.id == self.block.id }) else {
                Issue.record("The block is gone")
                throw CancellationError()
            }
            return block
        }
    }

    private func makeGraph(trainedFirstDay: Bool = true) throws -> Graph {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        profile.name = "Alex"
        context.insert(profile)
        let squat = Exercise()
        squat.name = "Squat"
        squat.kind = .mainLift
        squat.profile = profile
        context.insert(squat)
        let block = TrainingBlock()
        block.name = "H-Block"
        block.startDate = Self.date(0)
        block.profile = profile
        block.plannedOneRepMaxes = [squat.id: 140]
        context.insert(block)
        var weeks: [TrainingCycle] = []
        var days: [[TrainingDay]] = []
        for (index, name) in ["W1", "W2", "W3", "W4", "Deload"].enumerated() {
            let cycle = TrainingCycle()
            cycle.name = name
            cycle.sortOrder = index
            cycle.isRoot = index == 0
            cycle.isDeload = name == "Deload" ? true : nil
            cycle.block = block
            context.insert(cycle)
            weeks.append(cycle)
            days.append([0, 2].enumerated().map { order, offset in
                let day = TrainingDay()
                day.date = Self.date(index * 7 + offset, hour: 18)
                day.sortOrder = order
                day.cycle = cycle
                context.insert(day)
                let slot = PlannedExercise()
                slot.exercise = squat
                slot.plannedSets = 3
                slot.plannedReps = 5
                slot.targetRPE = 7
                context.insert(slot)
                day.exercises.append(slot)
                return day
            })
        }
        if trainedFirstDay {
            let trained = days[0][0]
            trained.status = .completed
            let set = LoggedSet()
            set.weight = 110
            set.reps = 5
            set.completedAt = Self.date(0, hour: 18)
            context.insert(set)
            trained.exercises.first?.loggedSets.append(set)
        }
        context.saveChanges()
        return Graph(
            container: container, profile: profile, block: block, weeks: weeks, days: days, squat: squat
        )
    }

    private func change(
        _ day: TrainingDay, to offset: Int? = nil, remove: Bool? = nil
    ) -> InterchangeBlockRevision.Day {
        InterchangeBlockRevision.Day(
            dayId: day.id, checksum: InterchangeDayChecksum.checksum(of: day), week: nil,
            date: offset.map { Self.date($0) }, note: nil, sessionType: nil, exercises: nil, cycling: nil,
            remove: remove
        )
    }

    private func errorCodes(_ validation: InterchangeBlockRevisionValidation) -> [InterchangePlanIssue.Code] {
        guard case .invalid(let errors, _) = validation else { return [] }
        return errors.map(\.code)
    }

    private func validated(
        _ validation: InterchangeBlockRevisionValidation
    ) throws -> InterchangeValidatedBlockRevision {
        guard case .valid(let revision) = validation else {
            Issue.record("Expected a valid revision, got \(validation)")
            throw CancellationError()
        }
        return revision
    }

    /// W3's days go, W4 and the deload move a week forward: the case of the issue.
    private func shortening(_ graph: Graph) -> InterchangeBlockRevision {
        graph.revision([
            change(graph.days[2][0], remove: true), change(graph.days[2][1], remove: true),
            change(graph.days[3][0], to: 14), change(graph.days[3][1], to: 16),
            change(graph.days[4][0], to: 21), change(graph.days[4][1], to: 23)
        ])
    }

    // MARK: - A week emptied by the revision

    @Test("An emptied middle week goes; the weeks after it move up, the deload keeps its name and mark")
    func sr_94fa80c6_ak_w6j3_emptiedWeekGoes() throws {
        let graph = try makeGraph()
        let untouched = graph.days[1].map { InterchangeDayChecksum.checksum(of: $0) }
        let revision = try validated(try graph.validate(shortening(graph)))
        #expect(revision.removedWeekIndices == [2])
        #expect(!revision.warnings.map(\.code).contains(.emptyWeek))

        _ = try graph.apply(revision)
        let block = try graph.reloadedBlock()
        let cycles = block.sortedCycles
        #expect(cycles.map(\.name) == ["W1", "W2", "W3", "Deload"])
        #expect(cycles.map(\.sortOrder) == [0, 1, 2, 3])
        #expect(cycles.map(\.id) == [graph.weeks[0].id, graph.weeks[1].id, graph.weeks[3].id, graph.weeks[4].id])
        #expect(cycles.map(\.isDeloadWeek) == [false, false, false, true])
        #expect(cycles[2].sortedDays.map(\.date) == [Self.date(14, hour: 18), Self.date(16, hour: 18)])
        #expect(cycles[3].sortedDays.map(\.date) == [Self.date(21, hour: 18), Self.date(23, hour: 18)])
        #expect(cycles[1].sortedDays.map { InterchangeDayChecksum.checksum(of: $0) } == untouched)
        #expect(cycles[0].sortedDays.first?.exercises.flatMap(\.loggedSets).map(\.weight) == [110])
        let allDays = try ModelContext(graph.container).fetch(FetchDescriptor<TrainingDay>())
        #expect(allDays.count == 8)
        #expect(try ModelContext(graph.container).fetch(FetchDescriptor<TrainingCycle>()).count == 4)
    }

    // MARK: - A week named under removeWeeks

    @Test("A week named under removeWeeks goes, already empty or with its days removed, and hands back their events")
    func sr_94fa80c6_ak_qjvc_namedWeekGoes() throws {
        let graph = try makeGraph()
        graph.days[4][0].calendarEventIdentifier = "event-deload"
        graph.context.saveChanges()
        let withDays = graph.revision(graph.days[4].map { change($0, remove: true) }, removeWeeks: [graph.weeks[4]])
        let revision = try validated(try graph.validate(withDays))
        #expect(revision.removedWeekIndices == [4])
        let applied = try graph.apply(revision)
        #expect(applied.removedCalendarEvents == ["event-deload"])
        var block = try graph.reloadedBlock()
        #expect(block.sortedCycles.map(\.name) == ["W1", "W2", "W3", "W4"])
        #expect(block.allDays.count == 8)
        #expect(try ModelContext(graph.container).fetch(FetchDescriptor<LoggedSet>()).count == 1)

        // The phantom week of the issue: emptied by hand earlier, removed by naming it alone.
        let phantom = try makeGraph()
        for day in phantom.days[3] {
            phantom.weeks[3].days.removeAll { $0.id == day.id }
            day.exercises.forEach { phantom.context.delete($0) }
            phantom.context.delete(day)
        }
        phantom.context.saveChanges()
        let named = try validated(try phantom.validate(phantom.revision([], removeWeeks: [phantom.weeks[3]])))
        #expect(named.operations.isEmpty)
        _ = try phantom.apply(named)
        block = try phantom.reloadedBlock()
        #expect(block.sortedCycles.map(\.name) == ["W1", "W2", "W3", "Deload"])
        #expect(block.allDays.count == 8)
    }

    // MARK: - What can't go

    @Test("A named week still holding a trained, past, running, unremoved or moved-in day is refused")
    func sr_94fa80c6_ak_w0g7_weekThatCantGo() throws {
        let graph = try makeGraph()
        let removeW3 = graph.revision([], removeWeeks: [graph.weeks[2]])
        #expect(errorCodes(try graph.validate(removeW3)) == [.revisionWeekNotRemovable, .revisionWeekNotRemovable])
        let removeW3Days = graph.revision(graph.days[2].map { change($0, remove: true) }, removeWeeks: [graph.weeks[2]])
        #expect(errorCodes(try graph.validate(removeW3Days, running: [graph.days[2][0].id]))
            .contains(.revisionSessionRunning))
        let trainedMonday = graph.revision([], removeWeeks: [graph.weeks[0]])
        #expect(errorCodes(try graph.validate(trainedMonday)).contains(.revisionWeekNotRemovable))

        var moveIn = change(graph.days[1][1])
        moveIn.week = graph.weeks[2].id.uuidString
        #expect(errorCodes(try graph.validate(graph.revision([moveIn], removeWeeks: [graph.weeks[2]])))
            .contains(.revisionWeekNotRemovable))
        let added = InterchangeBlockRevision.Day(
            week: graph.weeks[2].id.uuidString, date: Self.date(15),
            exercises: [InterchangePlan.Slot(
                exerciseId: graph.squat.id, newExerciseKey: nil, note: nil,
                sets: [InterchangePlan.PlannedSet(reps: 5, rpe: 7, weight: nil, durationSeconds: nil, isAMRAP: nil)]
            )]
        )
        #expect(errorCodes(try graph.validate(graph.revision([added], removeWeeks: [graph.weeks[2]])))
            .contains(.revisionWeekNotRemovable))
        #expect(errorCodes(try graph.validate(graph.revision([], removeWeeks: [graph.weeks[1], graph.weeks[1]])))
            .contains(.revisionUnknownWeek))

        // Trained between the preview and "Apply": nothing is written.
        let revision = try validated(try graph.validate(removeW3Days))
        graph.days[2][0].status = .completed
        graph.context.saveChanges()
        #expect(throws: InterchangeBlockRevisionImporter.ImportError.self) { try graph.apply(revision) }
        let block = try graph.reloadedBlock()
        #expect(block.sortedCycles.count == 5)
        #expect(block.allDays.count == 10)
    }

    @Test("Week 1 and a week later weeks were created from stay, empty, when emptied, and refuse removeWeeks")
    func sr_94fa80c6_ak_z6j1_protectedWeeksStay() throws {
        let graph = try makeGraph(trainedFirstDay: false)
        let sunday = Self.date(-1)
        let emptyW1 = graph.revision(graph.days[0].map { change($0, remove: true) })
        let revision = try validated(try graph.validate(emptyW1, now: sunday))
        #expect(revision.removedWeekIndices.isEmpty)
        #expect(revision.warnings.map(\.code).contains(.emptyWeek))
        _ = try graph.apply(revision, now: sunday)
        let block = try graph.reloadedBlock()
        #expect(block.sortedCycles.map(\.name) == ["W1", "W2", "W3", "W4", "Deload"])
        #expect(block.sortedCycles.first?.days.isEmpty == true)

        #expect(errorCodes(try graph.validate(graph.revision([], removeWeeks: [graph.weeks[0]]), now: sunday))
            .contains(.revisionWeekNotRemovable))

        let other = try makeGraph()
        other.weeks[3].generatedFromCycleId = other.weeks[2].id
        other.context.saveChanges()
        #expect(errorCodes(try other.validate(other.revision([], removeWeeks: [other.weeks[2]])))
            .contains(.revisionWeekNotRemovable))
        let emptyW3 = try validated(try other.validate(other.revision(other.days[2].map { change($0, remove: true) })))
        #expect(emptyW3.removedWeekIndices.isEmpty)
        #expect(emptyW3.warnings.map(\.code).contains(.emptyWeek))
        // Removing the generated week with its source lets both go.
        let both = try validated(try other.validate(other.revision(
            (other.days[2] + other.days[3]).map { change($0, remove: true) },
            removeWeeks: [other.weeks[2], other.weeks[3]]
        )))
        #expect(both.removedWeekIndices == [2, 3])

        // A block without a root marker keeps its first week too.
        let unmarked = try makeGraph(trainedFirstDay: false)
        unmarked.weeks[0].isRoot = false
        unmarked.context.saveChanges()
        let emptied = try validated(try unmarked.validate(
            unmarked.revision(unmarked.days[0].map { change($0, remove: true) }), now: sunday
        ))
        #expect(emptied.removedWeekIndices.isEmpty)
    }

    // MARK: - Preview

    @Test("The preview lists the removed week, the renumbered ones and the block's new last day")
    func sr_94fa80c6_ak_r00b_previewNamesRemovedWeek() throws {
        let graph = try makeGraph()
        let revision = try validated(try graph.validate(shortening(graph)))
        #expect(revision.shortensBlock)
        #expect(revision.removedWeekNames == ["W3"])
        #expect(revision.lastDay == Self.date(23))
        #expect(revision.finalWeekNames == ["W1", "W2", nil, "W3", "Deload"])
        #expect(revision.warnings.map(\.code).contains(.revisionShortensBlock))
        let diff = try #require(revision.diff)
        let removed = try #require(diff.weeks.first { $0.change == .removed })
        #expect(removed.name == "W3")
        #expect(removed.days.map(\.change) == [.removed, .removed])
        let renamed = try #require(diff.weeks.first { $0.oldName == "W4" })
        #expect(renamed.name == "W3")
        #expect(renamed.change == .changed)
        #expect(diff.weeks.contains { $0.name == "Deload" && $0.oldName == nil })
    }
}
