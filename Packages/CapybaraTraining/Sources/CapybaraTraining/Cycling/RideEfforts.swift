import Foundation

/// The hard segments of a planned ride (issue #1144): which ones they are, and the − / + on the
/// ride screen that moves the running and every coming one in steps of 5 % of the plan, down
/// when an interval gets too hard to finish, up on an unusually good day. Warm-up, recoveries and
/// cool-down keep their targets, and so does the plan.
///
/// Only for riding: which segments the analysis counts as work intervals stays with
/// `RideAnalysis.intervalIndices`, a narrower question.
nonisolated public enum RideEfforts {

    /// A segment is an effort when its target reaches this share of the hardest one's, so the
    /// steps of a 300/260/220 W ride and both halves of over-unders count, while a recovery doesn't.
    public static let shareOfHardest = 0.7
    /// A free segment of at most this many seconds is a sprint. It is ridden all-out, so it neither
    /// sets the bar for the other segments nor moves with them.
    public static let sprintSeconds = 20
    /// Beside sprints, the other segments are efforts of their own only from this share of the
    /// FTP on; below it they are the easy riding between the sprints.
    public static let steadyShareOfThreshold = 0.6
    /// One tap, in percent of the plan.
    public static let stepPercent = 5
    /// How far the efforts can be moved, in percent of the plan.
    public static let percentRange = -30...15
    /// Taps this close together in one segment are stored as one change.
    public static let joinSeconds = 10

    // MARK: - Which segments

    /// The efforts of `planned` (the targets without any change by hand), in order. Empty without
    /// a power target. A first segment easier than the one after it and a last one easier than the
    /// one before it are warm-up and cool-down, even when the ride is so easy that they come close.
    public static func indices(of planned: [RideSegment], thresholdWatts: Int?) -> [Int] {
        let targets = planned.map { segment -> Double? in
            guard segment.seconds > 0, !segment.holdsHeartRate, let watts = segment.ergTarget, watts > 0 else {
                return nil
            }
            return Double(watts)
        }
        let withTarget = planned.indices.filter { targets[$0] != nil }
        let sprints = withTarget.filter { planned[$0].mode == .free && planned[$0].seconds <= sprintSeconds }
        let others = withTarget.filter { !sprints.contains($0) }
        let hardestOther = others.compactMap { targets[$0] }.max() ?? 0
        let othersCount = sprints.isEmpty
            || thresholdWatts.map { hardestOther >= Double($0) * steadyShareOfThreshold } == true
        let pool = othersCount ? others : sprints
        let hardest = pool.compactMap { targets[$0] }.max() ?? 0
        var efforts = pool.filter { (targets[$0] ?? 0) >= hardest * shareOfHardest }
        if efforts.count > 1, let first = efforts.first, first == planned.startIndex,
           let own = targets[first], let next = targets[first + 1], own < next {
            efforts.removeFirst()
        }
        if efforts.count > 1, let last = efforts.last, last == planned.endIndex - 1,
           let own = targets[last], let previous = targets[last - 1], own < previous {
            efforts.removeLast()
        }
        return efforts
    }

    // MARK: - Where the ride is among them

    /// "Effort 5 of 16": the running effort, or the next one during a recovery.
    nonisolated public struct Progress: Equatable, Sendable {
        /// 1-based.
        public let number: Int
        public let count: Int
        /// The effort is still to come.
        public let isNext: Bool

        public init(number: Int, count: Int, isNext: Bool) {
            self.number = number
            self.count = count
            self.isNext = isNext
        }
    }

    /// The effort at or after segment `index`; nil after the last one and on a ride with fewer
    /// than two, which has nothing to count.
    public static func progress(_ efforts: [Int], at index: Int) -> Progress? {
        guard efforts.count > 1, let offset = efforts.firstIndex(where: { $0 >= index }) else { return nil }
        return Progress(number: offset + 1, count: efforts.count, isNext: efforts[offset] != index)
    }

    /// The seconds until the plan ends: what is left of the running segment and every later one.
    public static func remainingSeconds(_ segments: [RideSegment], position: RideTimeline.Position) -> Int {
        guard !position.isFinished, position.index < segments.count else { return 0 }
        return Int(position.remaining.rounded(.up)) + Array(segments[(position.index + 1)...]).totalSeconds
    }

    /// The segment that comes after `index`, passing over any without a length; nil in the last one.
    public static func nextSegment(_ segments: [RideSegment], after index: Int) -> RideSegment? {
        segments.indices.first { $0 > index && segments[$0].seconds > 0 }.map { segments[$0] }
    }

    /// By how many watts each change by hand moved the segment it came in; `resolve` gives the ride's
    /// segments under some of its changes.
    static func shifts(
        _ changes: [RideFormChange], resolve: ([RideFormChange]) -> [RideSegment]
    ) -> [RideMetrics.EffortShift] {
        changes.indices.compactMap { offset in
            let change = changes[offset]
            guard change.isEffortChange, change.effortSegments?.contains(change.segment) == true else { return nil }
            let before = resolve(Array(changes[..<offset]))
            let after = resolve(Array(changes[...offset]))
            guard before.indices.contains(change.segment), after.indices.contains(change.segment),
                  let from = before[change.segment].power?.midpoint, let to = after[change.segment].power?.midpoint
            else { return nil }
            return RideMetrics.EffortShift(segment: change.segment, second: change.second, watts: to - from)
        }
    }

    // MARK: - The control

    /// What the − / + shows and changes at one moment of the ride.
    nonisolated public struct Control: Equatable, Sendable {
        /// The running effort, else the next one: the one the watts are of.
        public let effort: Int
        /// The running and every coming effort, the ones a tap moves.
        public let affected: [Int]
        /// How far they are moved now, in percent of the plan; 0 = as planned.
        public let percent: Int
        /// The shown effort's target as planned and as it is now, a cut of the heart-rate brake in it
        /// included, so it is the number the power card shows.
        public let plannedWatts: Int
        public let targetWatts: Int

        public init(effort: Int, affected: [Int], percent: Int, plannedWatts: Int, targetWatts: Int) {
            self.effort = effort
            self.affected = affected
            self.percent = percent
            self.plannedWatts = plannedWatts
            self.targetWatts = targetWatts
        }

        /// The percentage after one more tap; nil at the end of the range.
        public func percent(raised: Bool) -> Int? {
            let next = percent + (raised ? RideEfforts.stepPercent : -RideEfforts.stepPercent)
            return RideEfforts.percentRange.contains(next) ? next : nil
        }
    }

    /// The control in segment `index` of `planned` (without changes by hand and brake steps); nil
    /// where there is nothing to move: after the last effort, and while a segment runs whose watts
    /// follow the heart rate.
    public static func control(
        planned: [RideSegment], efforts: [Int], changes: [RideFormChange], at index: Int
    ) -> Control? {
        let affected = efforts.filter { $0 >= index }
        guard planned.indices.contains(index), !planned[index].holdsHeartRate,
              let effort = affected.first, planned.indices.contains(effort),
              let plannedWatts = planned[effort].ergTarget
        else { return nil }
        let moved = RideFormChange.apply(changes.filter { $0.isEffortChange || $0.isBrakeStep }, to: planned)
        return Control(
            effort: effort, affected: affected, percent: RideFormChange.effortPercent(in: changes, segment: effort),
            plannedWatts: plannedWatts, targetWatts: moved[effort].ergTarget ?? plannedWatts
        )
    }
}

extension TrainingDay {
    /// Issue #1144: the segments as the ride started with them, before any change during it. The
    /// efforts are picked from these, so a form hint taken on the way never drops one.
    public var rideSegmentsAtStart: [RideSegment] { resolvedRideSegments(changes: []) }

    /// Issue #1144: the segments as `effectiveRideSegments` has them, but with neither the efforts
    /// moved by hand nor the heart-rate brake's steps: what the − / + counts its percent from.
    public var rideSegmentsAsPlanned: [RideSegment] {
        resolvedRideSegments(changes: rideFormChanges.filter { !$0.isBrakeStep && !$0.isEffortChange })
    }

    /// Issue #1144: the segments as `effectiveRideSegments` has them, but without the efforts
    /// moved by hand. The analysis picks the work intervals from these: an interval turned down a
    /// lot is still the same interval.
    public var rideSegmentsBeforeEfforts: [RideSegment] {
        resolvedRideSegments(changes: rideFormChanges.filter { !$0.isEffortChange })
    }

    /// Whether the rider moved the efforts by hand during this ride.
    public var hasEffortChange: Bool { rideFormChanges.contains(where: \.isEffortChange) }

    /// Issue #1144: the ride's efforts; none in a test, which is ridden all-out by feel.
    /// `planned` are the ride's segments without any change (`rideSegmentsAtStart`, before the start
    /// the previewed ones).
    public func rideEfforts(in planned: [RideSegment], profile: PowerProfile?) -> [Int] {
        guard rideTemplate?.category != .test, RecordPowerTest.efforts(in: planned) == nil else { return [] }
        return RideEfforts.indices(of: planned, thresholdWatts: profile?.watts(for: .threshold))
    }

    /// Issue #1144: by how many watts each change by hand moved the segment it came in, for the time
    /// in target of the seconds before and after it.
    public var rideEffortShifts: [RideMetrics.EffortShift] {
        RideEfforts.shifts(rideFormChanges) { resolvedRideSegments(changes: $0) }
    }
}
