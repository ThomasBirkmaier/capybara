import Foundation

/// Reading a ride's profile chart (issue #989, SR-b55020): which segment's bar lies under the
/// finger, which segment is shown after taps and drags, and where a segment sits in the ride.
/// The app draws the bars and the readout box; this type only decides what they show.
nonisolated public enum RideProfileReadout {

    /// The segment whose bar lies under `x` on a strip `totalWidth` wide, laid out as the strips
    /// draw it: `widths` are the bars' shares of the room left after the gaps (they need not add
    /// up to 1; they are scaled to do so), `spacing` the gap between two bars. A gap goes to the
    /// nearer bar, the earlier one on a tie; before the first or after the last bar the first or
    /// the last. Nil without bars or room.
    public static func segmentIndex(
        atX x: Double, widths: [Double], totalWidth: Double, spacing: Double
    ) -> Int? {
        let shares = widths.map { max($0, 0) }
        let sum = shares.reduce(0, +)
        guard !shares.isEmpty, sum > 0, totalWidth > 0, x.isFinite else { return nil }
        let gaps = spacing * Double(shares.count - 1)
        let usable = max(totalWidth - gaps, 0)
        var start = 0.0
        var previousEnd: Double?
        for (index, share) in shares.enumerated() {
            let end = start + usable * share / sum
            if x < start {
                // In the gap before this bar (or before the first): the nearer neighbour.
                guard let previousEnd else { return index }
                return x - previousEnd <= start - x ? index - 1 : index
            }
            if x <= end { return index }
            previousEnd = end
            start = end + spacing
        }
        return shares.count - 1
    }

    /// The bars' centres on a strip `totalWidth` wide, laid out like `segmentIndex(atX:…)`.
    public static func centers(widths: [Double], totalWidth: Double, spacing: Double) -> [Double] {
        let shares = widths.map { max($0, 0) }
        let sum = shares.reduce(0, +)
        guard sum > 0 else { return shares.map { _ in 0 } }
        let usable = max(totalWidth - spacing * Double(max(shares.count - 1, 0)), 0)
        var start = 0.0
        return shares.map { share in
            let width = usable * share / sum
            defer { start += width + spacing }
            return start + width / 2
        }
    }

    /// Where segment `index` starts and ends in the ride, in seconds from its start: the
    /// durations before it, and that plus its own. Negative durations count as zero; nil for an
    /// index outside the ride.
    public static func timeRange(of index: Int, seconds: [Int]) -> ClosedRange<Int>? {
        guard seconds.indices.contains(index) else { return nil }
        let start = seconds[..<index].reduce(0) { $0 + max($1, 0) }
        return start...(start + max(seconds[index], 0))
    }

    /// What the chart shows: a segment kept by a tap, replaced while the held finger is on the
    /// chart. Taps toggle. A held finger that moves across segments shows each in turn and leaves
    /// nothing shown when it lifts; one that stays on its segment counts as a tap on it.
    public struct Selection: Equatable, Sendable {
        /// The segment a tap keeps shown.
        public private(set) var kept: Int?
        /// The segment under the held finger, while it touches the chart.
        public private(set) var dragged: Int?
        /// Whether the held finger has left the segment it went down on.
        private var movedAcross = false

        public init(kept: Int? = nil) {
            self.kept = kept
        }

        /// The segment to show: the one under the finger, else the kept one.
        public var shown: Int? { dragged ?? kept }

        /// A tap on segment `index`: keeps it, or hides it when it was the kept one.
        public mutating func tap(_ index: Int) {
            dragged = nil
            movedAcross = false
            kept = kept == index ? nil : index
        }

        /// The held finger is over segment `index`.
        public mutating func drag(to index: Int) {
            if let dragged, dragged != index { movedAcross = true }
            dragged = index
        }

        /// The held finger lifts: after moving across segments nothing stays shown; when it
        /// stayed on one, that counts as a tap on it.
        public mutating func endDrag() {
            guard let held = dragged else { return }
            if movedAcross {
                dragged = nil
                kept = nil
                movedAcross = false
            } else {
                tap(held)
            }
        }

        /// The touch is taken away (the page scrolls instead): the finger's segment goes, the
        /// kept one stays.
        public mutating func cancelDrag() {
            dragged = nil
            movedAcross = false
        }

        /// Steps the kept segment by `step` within `count` segments (VoiceOver's adjustable
        /// action): from nothing kept, forward starts at the first and back at the last.
        public mutating func step(by step: Int, count: Int) {
            dragged = nil
            movedAcross = false
            guard count > 0 else {
                kept = nil
                return
            }
            if let kept {
                self.kept = min(max(kept + step, 0), count - 1)
            } else {
                kept = step >= 0 ? 0 : count - 1
            }
        }
    }
}
