import Foundation

/// Issue #1094: the comparison of a finished ride with the last ride of the same session colours
/// only a change beyond the ride-to-ride noise. Smaller changes stay grey, so "Decoupling +0.1 %"
/// no longer reads as a warning.
///
/// The limits are small on purpose, below the 6 % `RideTrend` needs to call a rider fitter: the
/// colour only says that a figure moved, not that the form changed. Watts per beat scatter by
/// about 3 % from ride to ride (issue #748), the heart rate by a few beats, and decoupling by
/// about a point.
nonisolated public enum RideComparisonTone: Equatable, Sendable {
    case better
    case worse
    /// Within the noise: grey.
    case steady

    /// The figures the comparison card shows.
    public enum Figure: Sendable {
        /// Watts per heartbeat; higher is better.
        case efficiency
        /// Average heart rate over the work seconds in bpm; lower is better.
        case heartRate
        /// Heart-rate decoupling in percent; lower is better.
        case decoupling
    }

    /// The smallest change of efficiency that colours, as a share of the last ride's.
    public static let efficiencyShare = 0.03
    /// The smallest change of heart rate that colours, in bpm.
    public static let heartRateBeats = 3.0
    /// The smallest change of decoupling that colours, in percentage points.
    public static let decouplingPoints = 1.0

    /// The tone of `delta` for `figure`. A change exactly at its limit colours.
    public static func tone(of delta: RideAnalysis.Delta, _ figure: Figure) -> RideComparisonTone {
        let change = delta.change
        let limit: Double
        let higherIsBetter: Bool
        switch figure {
        case .efficiency:
            guard delta.previous > 0 else { return .steady }
            limit = abs(delta.previous) * efficiencyShare
            higherIsBetter = true
        case .heartRate:
            limit = heartRateBeats
            higherIsBetter = false
        case .decoupling:
            limit = decouplingPoints
            higherIsBetter = false
        }
        // A hair below the limit still counts as reaching it, against binary fractions.
        guard abs(change) >= limit - 1e-9 else { return .steady }
        return (change > 0) == higherIsBetter ? .better : .worse
    }
}
