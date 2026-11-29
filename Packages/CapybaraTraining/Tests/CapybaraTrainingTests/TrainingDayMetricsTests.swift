import Testing
import Foundation
@testable import CapybaraTraining

/// `TrainingDayMetrics.averageRPE(_:)` — the whole-day (not split by main-lift/accessory class)
/// overload issue #392's `CalendarEventContent` bottom line consumes.
@Suite("TrainingDayMetrics.averageRPE(_:)")
struct TrainingDayMetricsAverageRPETests {

    private func result(rpes: [Double?], mainLift: Bool = true) -> TrainingDayMetrics.ExerciseResult {
        TrainingDayMetrics.ExerciseResult(
            sets: rpes.map { TrainingDayMetrics.SetResult(reps: 5, weight: 100, rpe: $0) },
            isMainLift: mainLift
        )
    }

    @Test("averages rated sets across BOTH main-lift and accessory classes, unlike the split overload")
    func sr_9b741768_ak_wh4y_averagesAcrossBothClasses() {
        let results = [
            result(rpes: [8, 9], mainLift: true),
            result(rpes: [6], mainLift: false)
        ]
        #expect(TrainingDayMetrics.averageRPE(results) == (8.0 + 9.0 + 6.0) / 3.0)
    }

    @Test("sets without a logged RPE are excluded from the average")
    func sr_9b741768_ak_wh4y_excludesUnratedSets() {
        let results = [result(rpes: [8, nil, 10])]
        #expect(TrainingDayMetrics.averageRPE(results) == 9.0)
    }

    @Test("nil when nothing anywhere was rated")
    func sr_9b741768_ak_wh4y_nilWhenNothingRated() {
        let results = [result(rpes: [nil, nil], mainLift: true), result(rpes: [nil], mainLift: false)]
        #expect(TrainingDayMetrics.averageRPE(results) == nil)
    }

    @Test("nil for an empty result list")
    func sr_9b741768_ak_wh4y_nilForEmptyResults() {
        #expect(TrainingDayMetrics.averageRPE([]) == nil)
    }
}
