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
        /// the curve; before, the general chart (slope 0) with the general fatigue.
        public var personal: Bool
        /// Issue #1091: the learned fatigue per set (drop of the log share for each set of the lift
        /// before, that day), to three decimals, and one standard deviation of it. Absent in an
        /// export of rules version 10 or older, whose weights knew no fatigue.
        public var fatigue: Double?
        public var fatigueDeviation: Double?

        public init(
            exerciseId: UUID, slope: Double, deviation: Double, measuredDays: Int, personal: Bool,
            fatigue: Double? = nil, fatigueDeviation: Double? = nil
        ) {
            self.exerciseId = exerciseId
            self.slope = slope
            self.deviation = deviation
            self.measuredDays = measuredDays
            self.personal = personal
            self.fatigue = fatigue
            self.fatigueDeviation = fatigueDeviation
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
                        measuredDays: learned.measuredDays, personal: learned.isPersonal,
                        fatigue: (learned.fatigue * 1000).rounded() / 1000,
                        fatigueDeviation: (learned.fatigueDeviation * 1000).rounded() / 1000
                    )
                }
        }

        /// The curves the app reads from `records`: the slope and fatigue of every personal one
        /// (the general fatigue where a record has none).
        public static func curves(_ records: [LoadCurveRecord]?) -> LoadCurves {
            var lifts: [UUID: LoadCurve.Learned] = [:]
            for record in records ?? [] {
                lifts[record.exerciseId] = LoadCurve.Learned(
                    slope: record.slope, deviation: record.deviation,
                    measuredDays: record.personal ? max(record.measuredDays, LoadCurve.minimumPersonalDays) : 0,
                    fatigue: record.fatigue ?? LoadCurve.generalFatigue,
                    fatigueDeviation: record.fatigueDeviation ?? LoadCurve.athleteFatigueDeviation
                )
            }
            return LoadCurves(lifts: lifts)
        }
    }
}
