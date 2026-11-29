import Foundation

public extension InterchangeExport {
    /// One variation's factor learned from its own sets in the profile (issue #735,
    /// `FactorEstimate.VariationFactor`): what the sets say next to the entered factor, and the
    /// proposal the app shows when they clearly disagree.
    nonisolated struct LearnedFactorRecord: Codable, Equatable, Sendable {
        /// The variation's `Exercise.id`.
        public var exerciseId: UUID
        /// Its base lift's `Exercise.id`.
        public var baseExerciseId: UUID
        /// The factor in force.
        public var entered: Double
        /// The learned factor, to three decimals.
        public var factor: Double
        /// One standard deviation of it as a share of the factor, to three decimals.
        public var deviation: Double
        /// Calendar days whose sets measured the factor.
        public var measuredDays: Int
        /// The factor the app proposes (to 0.01); absent while none is due.
        public var proposed: Double?

        public init(
            exerciseId: UUID, baseExerciseId: UUID, entered: Double, factor: Double, deviation: Double,
            measuredDays: Int, proposed: Double? = nil
        ) {
            self.exerciseId = exerciseId
            self.baseExerciseId = baseExerciseId
            self.entered = entered
            self.factor = factor
            self.deviation = deviation
            self.measuredDays = measuredDays
            self.proposed = proposed
        }

        /// The records of `factors`, by exercise id; nil without any, so the file leaves them out.
        public static func records(_ factors: [UUID: FactorEstimate.VariationFactor]) -> [LearnedFactorRecord]? {
            guard !factors.isEmpty else { return nil }
            return factors.values
                .sorted { $0.id.uuidString < $1.id.uuidString }
                .map { factor in
                    LearnedFactorRecord(
                        exerciseId: factor.id, baseExerciseId: factor.baseId, entered: factor.entered,
                        factor: (factor.learned.factor * 1000).rounded() / 1000,
                        deviation: (factor.learned.deviation * 1000).rounded() / 1000,
                        measuredDays: factor.learned.measuredDays, proposed: factor.proposal?.proposed
                    )
                }
        }
    }
}
