import Foundation

/// What the record test reads beyond the sets themselves, worked out once for a pass over many
/// blocks and lifts (issue #702): the profile's 1RM snapshots in order (`SnapshotTimeline`) and
/// each main lift's running estimate. Worked out anew for every block a lift appears in, both
/// made the export's weekly series grow with the square of the history.
///
/// Made for one pass and then dropped: it doesn't notice training logged or a 1RM entered
/// afterwards.
final class RecordSources {
    let timeline: SnapshotTimeline
    /// Governs the estimate's days and the record test's same-day checks.
    let calendar: Calendar
    /// The athlete's load curves (issue #734): plan weights, implied 1RMs and the estimate read them.
    let curves: LoadCurves
    /// Whether the points say which sets were records. Off for a caller that reads only the estimated
    /// 1RMs (the export's weekly series, the trend samples): the test is most of their cost.
    let testsRecords: Bool
    private var estimates: [UUID: OneRepMaxEstimate.RecordHistory] = [:]
    /// How often a lift's history was read for its estimate; for the tests.
    private(set) var readCount = 0

    init(
        snapshots: [StrengthSnapshot], curves: LoadCurves = .standard, calendar: Calendar = .current,
        testsRecords: Bool = true
    ) {
        self.testsRecords = testsRecords
        timeline = SnapshotTimeline(snapshots)
        self.curves = curves
        self.calendar = calendar
    }

    /// The measurements and running estimate of `metric` (`LiftProgression.recordHistory`), read
    /// from the lift's whole history the first time it is asked for.
    func estimate(for metric: Exercise) -> OneRepMaxEstimate.RecordHistory {
        guard testsRecords else { return .none }
        if let known = estimates[metric.id] { return known }
        readCount += 1
        let history = LiftProgression.recordHistory(for: metric, curves: curves, calendar: calendar)
        estimates[metric.id] = history
        return history
    }
}
