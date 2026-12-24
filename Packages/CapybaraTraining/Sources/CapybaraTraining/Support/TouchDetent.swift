import Foundation

/// Issue #1092: the points where a drag or a chart reading is felt. A row swiped sideways and the
/// resume bar pulled up click once when letting go starts to act and once when the finger takes
/// it back; a row swiped far enough to act in full knocks once, more firmly. Reading a chart
/// clicks once per data point, more firmly on a line's highest value. The resume bar gives way
/// less the farther it is pulled. Only when a cue is due is decided here; how it feels is the
/// app's (`CapyHaptics`).
nonisolated public enum TouchDetent {

    /// What the athlete feels at a detent.
    public enum Cue: Equatable, Sendable {
        /// A drag reached the point where letting go acts, or went back below it (and below the
        /// full point, back to where letting go acts as a partial swipe).
        case threshold
        /// A row swipe reached the point where letting go acts in full.
        case full
        /// A chart reading moved to another data point.
        case point
        /// A chart reading moved to the highest value of its line.
        case peak
    }

    /// How far, in points, a swipeable row must be dragged sideways before letting go acts.
    public static let rowThreshold: Double = 80
    /// The share of its width a row must be swiped to the left to act in full.
    public static let rowFullFraction: Double = 0.6
    /// How far, in points, the resume bar of a paused session must be pulled up before letting go
    /// resumes it.
    public static let resumeThreshold: Double = 40
    /// The farthest, in points, the resume bar moves however far it is pulled.
    public static let resumeLimit: Double = 80

    /// One drag's detents: the point where letting go acts and, for a row swiped to the left, a
    /// farther point where it acts in full. Each one is felt when the drag reaches it and again
    /// when the drag goes back below it, never twice in a row.
    public struct Drag: Equatable, Sendable {
        public let threshold: Double
        public let full: Double?
        /// 0 below the threshold, 1 from the threshold, 2 from the full point.
        public private(set) var level = 0

        public init(threshold: Double, full: Double? = nil) {
            self.threshold = threshold
            // A full point at or inside the threshold would never be a step of its own.
            self.full = full.flatMap { $0 > threshold ? $0 : nil }
        }

        /// A row dragged sideways: full only for a swipe to the left (`towardFull`), and only once
        /// the row is wide enough for the full point to lie past the threshold.
        public static func row(width: Double, towardFull: Bool) -> Drag {
            Drag(threshold: TouchDetent.rowThreshold, full: towardFull ? width * TouchDetent.rowFullFraction : nil)
        }

        /// The resume bar of a paused session pulled up.
        public static func resumeBar() -> Drag {
            Drag(threshold: TouchDetent.resumeThreshold)
        }

        /// The drag now stands `distance` points from where it started, in the direction that
        /// acts (a drag the other way is 0). Returns the cue to feel now, if any.
        public mutating func moved(to distance: Double) -> Cue? {
            let reached: Int
            if let full, distance >= full {
                reached = 2
            } else if distance >= threshold {
                reached = 1
            } else {
                reached = 0
            }
            guard reached != level else { return nil }
            level = reached
            return reached == 2 ? .full : .threshold
        }

        /// The finger lifted: the next drag starts below every point.
        public mutating func released() {
            level = 0
        }
    }

    /// How far the resume bar moves when the finger pulled it `distance` points up: almost the
    /// whole way at first, ever less the farther the pull, never `resumeLimit` or more. No pull,
    /// a pull downward or an invalid distance leaves it in its place.
    public static func resisted(_ distance: Double, limit: Double = resumeLimit) -> Double {
        guard distance > 0, distance.isFinite, limit > 0 else { return 0 }
        return limit * (1 - exp(-distance / limit))
    }

    /// The cue when a chart reading moves from the point `old` to `new` (nil before the reading
    /// begins and once the finger lifts): none while it stays on a point or when it ends, the
    /// firmer one where the new point is its line's highest.
    public static func readoutCue<Point: Equatable>(from old: Point?, to new: Point?, isPeak: Bool) -> Cue? {
        guard let new, new != old else { return nil }
        return isPeak ? .peak : .point
    }

    /// Whether `value` is the highest of `values`. A line whose values are all the same has no
    /// highest; values that aren't finite don't count.
    public static func isPeak(_ value: Double, in values: [Double]) -> Bool {
        let finite = values.filter(\.isFinite)
        guard value.isFinite, let highest = finite.max(), let lowest = finite.min(), highest > lowest else {
            return false
        }
        return value >= highest
    }
}
