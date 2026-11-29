import Foundation

/// The left/right balance of a ride (issue #495): how much of the power came from the left leg,
/// from the 1 Hz recording of two-sided power-meter pedals (`RideSamples.balance`). Only seconds
/// with pedaling (power > 0) count, since a balance while coasting says nothing, and each second
/// weighs by its power, so the share is the left leg's share of the work: an easy second moves
/// it less than a hard one.
nonisolated public enum RideBalance {
    /// A left share inside this range counts as balanced (green in the overview).
    public static let balancedRange = 48.0...52.0

    public static func isBalanced(_ left: Double) -> Bool {
        balancedRange.contains(left)
    }

    /// The left share in percent over the pedaling seconds within `range` (all seconds when nil),
    /// weighted by power; nil without any.
    public static func leftShare(_ samples: RideSamples, in range: Range<Int>? = nil) -> Double? {
        leftShare(power: samples.power, balance: samples.balance, in: range)
    }

    /// The same for per-second series side by side (issue #593: an imported ride's): `power` in
    /// W, `balance` the left share in 0.1 %.
    public static func leftShare(power: [Int?], balance: [Int?], in range: Range<Int>? = nil) -> Double? {
        let all = 0..<min(power.count, balance.count)
        let seconds = range.map { $0.clamped(to: all) } ?? all
        var work = 0.0
        var leftWork = 0.0
        for second in seconds {
            guard let watts = power[second], watts > 0, let tenths = balance[second] else {
                continue
            }
            work += Double(watts)
            leftWork += Double(watts) * Double(tenths) / 10
        }
        return work > 0 ? leftWork / work : nil
    }

    /// The left share as 10-second means for the chart; nil for a bucket without pedaling.
    public static func trace(_ samples: RideSamples) -> [Double?] {
        trace(power: samples.power, balance: samples.balance)
    }

    /// The same for per-second series side by side.
    public static func trace(power: [Int?], balance: [Int?]) -> [Double?] {
        let count = min(power.count, balance.count)
        return stride(from: 0, to: count, by: 10).map { start in
            leftShare(power: power, balance: balance, in: start..<min(start + 10, count))
        }
    }

    /// The facts behind the sentence under the chart; the app words it.
    nonisolated public enum Note: Equatable, Sendable {
        /// The whole ride and every interval balanced.
        case even
        /// The whole ride balanced, but this interval (1-based, in ridden order) was not; it is the
        /// one furthest from 50 %.
        case evenExcept(interval: Int, left: Double)
        /// The whole ride leaned to one side.
        case uneven(left: Double)
    }

    /// `intervalShares` are the intervals' left shares in ridden order (nil without data).
    public static func note(left: Double, intervalShares: [Double?]) -> Note {
        guard isBalanced(left) else { return .uneven(left: left) }
        let outliers = intervalShares.enumerated().compactMap { offset, share -> (Int, Double)? in
            guard let share, !isBalanced(share) else { return nil }
            return (offset + 1, share)
        }
        guard let worst = outliers.max(by: { abs($0.1 - 50) < abs($1.1 - 50) }) else { return .even }
        return .evenExcept(interval: worst.0, left: worst.1)
    }
}
