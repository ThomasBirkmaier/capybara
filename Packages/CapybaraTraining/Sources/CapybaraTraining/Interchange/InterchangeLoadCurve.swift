import Foundation

public extension InterchangeExport {
    /// One main lift's load curve in the profile (issue #734, `LoadCurve.Learned`): the learned
    /// slope with its spread and the days behind it, and whether it is in force.
    nonisolated struct LoadCurveRecord: Codable, Equatable, Sendable {
        public var exerciseId: UUID
        /// The learned slope (change of the log share per 10 reps to failure), to three decimals.
        public var slope: Double
        /// One standard deviation of it, to three decimals.
        public var deviation: Double
        /// Training days whose sets taught the curve.
        public var measuredDays: Int
        /// `true` once the lift has `LoadCurve.minimumPersonalDays` such days: the app then reads
        /// the curve; before, the general chart (slope 0).
        public var personal: Bool

        public init(exerciseId: UUID, slope: Double, deviation: Double, measuredDays: Int, personal: Bool) {
            self.exerciseId = exerciseId
            self.slope = slope
            self.deviation = deviation
            self.measuredDays = measuredDays
            self.personal = personal
        }

        /// The records of `curves`, by exercise id; nil without any, so the file leaves them out.
        public static func records(_ curves: LoadCurves) -> [LoadCurveRecord]? {
            guard !curves.lifts.isEmpty else { return nil }
            return curves.lifts
                .sorted { $0.key.uuidString < $1.key.uuidString }
                .map { id, learned in
                    LoadCurveRecord(
                        exerciseId: id, slope: (learned.slope * 1000).rounded() / 1000,
                        deviation: (learned.deviation * 1000).rounded() / 1000,
                        measuredDays: learned.measuredDays, personal: learned.isPersonal
                    )
                }
        }

        /// The curves the app reads from `records`: the slope of every personal one.
        public static func curves(_ records: [LoadCurveRecord]?) -> LoadCurves {
            var lifts: [UUID: LoadCurve.Learned] = [:]
            for record in records ?? [] {
                lifts[record.exerciseId] = LoadCurve.Learned(
                    slope: record.slope, deviation: record.deviation,
                    measuredDays: record.personal ? max(record.measuredDays, LoadCurve.minimumPersonalDays) : 0
                )
            }
            return LoadCurves(lifts: lifts)
        }
    }
}
