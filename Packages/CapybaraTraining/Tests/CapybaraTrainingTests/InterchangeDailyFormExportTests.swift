import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #1117: the export names each exercise's answer to its day-form suggestion, so Claude can
/// read a session's weights with it; the day's checksum stays as it was.
@Suite("Day-form answer in the export (#1117)")
@MainActor
struct InterchangeDailyFormExportTests {

    private func makeDay(context: ModelContext) -> (TrainingDay, PlannedExercise) {
        let day = TrainingDay()
        day.date = Date(timeIntervalSince1970: 1_796_122_800)
        context.insert(day)
        let squat = Exercise()
        squat.name = "Squat"
        squat.kind = .mainLift
        context.insert(squat)
        let slot = PlannedExercise()
        slot.exercise = squat
        slot.plannedSets = 2
        slot.plannedReps = 5
        slot.targetRPE = 8
        slot.day = day
        day.exercises.append(slot)
        context.insert(slot)
        return (day, slot)
    }

    @Test("Each exercise carries the athlete's answer, in both files, and the checksum ignores it")
    func sr_bb3ca36a_ak_rqkq_exportsTheAnswerOutsideTheChecksum() throws {
        let container = try TestSchema.makeContainer()
        let (day, slot) = makeDay(context: container.mainContext)
        let before = InterchangeDayChecksum.checksum(of: day)
        #expect(InterchangeExportBuilder.dayRecord(day).exercises.first?.dailyForm == nil)

        slot.dailyFormDecision = .dismissed
        let record = InterchangeExportBuilder.dayRecord(day)
        #expect(record.exercises.first?.dailyForm == "dismissed")
        let compact = InterchangeCompactExport.slot(try #require(record.exercises.first), timeBase: nil)
        #expect(compact.dailyForm == "dismissed")
        #expect(InterchangeDayChecksum.checksum(of: day) == before)
        #expect(InterchangeDayChecksum.checksum(of: record) == before)

        slot.dailyFormDecision = .accepted
        #expect(InterchangeExportBuilder.dayRecord(day).exercises.first?.dailyForm == "accepted")
        #expect(InterchangeDayChecksum.checksum(of: day) == before)
    }
}
