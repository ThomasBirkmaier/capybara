import Foundation

/// All-time progress for one exercise (issue #431): where `LiftProgression` shows a single block's
/// plan-vs-actual trend, this walks every completed session the exercise was ever performed in —
/// across every block, open, closed or archived — and condenses each calendar day into one point.
/// Backs `ExerciseHistoryView`, shown by the Statistics screen's Exercise segment ("All time"),
/// the exercise editor and the 1RM history screen.
///
/// History spans the same slots `PersonalBest.history` does (`Exercise.effectiveHistorySlots`):
/// planned as this exercise and not substituted away, plus every slot substituted TO it. Only
/// `.completed` days with at least one performed set contribute; planned/skipped days and the
/// plan itself are ignored. Slots are pooled by `calendar.startOfDay(for: day.date)`, so two
/// slots on one day — or two days of different blocks dated the same calendar day — merge into
/// one point (`dayIDs` lists every contributing day). The exercise-level skip is ignored, like
/// `LiftProgression`. Axes come from the exercise's CURRENT load/target settings.
///
/// The record star reuses `LiftProgression.isRecord`: its baseline (`recordBaseline`) is the latest
/// profile snapshot strictly before the set, never a block's frozen pin, so the test is already
/// block-independent and one 1RM timeline serves every block. The known same-calendar-day gap
/// documented there applies here too — and is slightly likelier, since same-date days of different
/// blocks merge into one point.
///
/// MainActor-isolated by the project default since `points`/`summary` read `@Model` objects; the
/// value types and the chart helpers are `nonisolated`.
public enum ExerciseHistory {

    /// Which chart an exercise's axes support, in display order.
    nonisolated public enum Chart: Hashable, Sendable {
        case loggedMax, estimatedOneRM, maxReps, longestHold
        /// Bodyweight + weight (review 53): the day's top added weight, which the reps follow.
        case addedWeight
    }

    /// One calendar day's reading. A field is nil when that value isn't worth showing — never
    /// zero. `id` is the start of the calendar day, unique per point.
    nonisolated public struct Point: Identifiable, Equatable {
        public let id: Date
        public let date: Date
        /// Every `TrainingDay.id` pooled into this point.
        public let dayIDs: [UUID]
        /// The day's top set (loaded reps): the first set at the heaviest weight, never decided
        /// by RPE (`LiftProgression.firstWorkingSet`, issue #504).
        public var topWeight: Double?
        public var topReps: Int?
        /// RPE of that top set — the first working set.
        public var firstWorkingSetRPE: Double?
        /// RPE of the day's last performed set that carries one (loaded reps).
        public var lastSetRPE: Double?
        /// Running maximum of `topWeight` up to and including this point (loaded reps).
        public var bestWeightToDate: Double?
        /// Max `OneRepMax.estimated` over the day's performed sets that pass
        /// `OneRepMax.isReliableEstimate` (RPE ≥ 7, at most 8 reps; issue #503); nil when none does.
        public var estimatedOneRM: Double?
        /// True when a performed set cleared `OneRepMax.newRecord` against the tracked max then.
        public var isRecord: Bool
        /// Most reps in one set (bodyweight reps exercise).
        public var maxReps: Int?
        /// Bodyweight + weight (review 53): the added weight of the day's top set, ranked by added
        /// weight, then reps (`LiftProgression.firstWorkingSet`); its reps are `topReps`. nil when
        /// the day added no weight.
        public var topAddedWeight: Double?
        /// Longest hold in seconds (`.time` exercise).
        public var longestHold: Double?

        public init(
            date: Date, dayIDs: [UUID], topWeight: Double? = nil, topReps: Int? = nil,
            firstWorkingSetRPE: Double? = nil, lastSetRPE: Double? = nil,
            bestWeightToDate: Double? = nil, estimatedOneRM: Double? = nil,
            isRecord: Bool = false, maxReps: Int? = nil, longestHold: Double? = nil
        ) {
            self.id = date
            self.date = date
            self.dayIDs = dayIDs
            self.topWeight = topWeight
            self.topReps = topReps
            self.firstWorkingSetRPE = firstWorkingSetRPE
            self.lastSetRPE = lastSetRPE
            self.bestWeightToDate = bestWeightToDate
            self.estimatedOneRM = estimatedOneRM
            self.isRecord = isRecord
            self.maxReps = maxReps
            self.longestHold = longestHold
        }
    }

    /// The heaviest top set ever logged.
    nonisolated public struct BestLift: Equatable {
        public let weight: Double
        /// nil when the day's top set carries no rep count worth showing.
        public let reps: Int?
        public let date: Date

        public init(weight: Double, reps: Int?, date: Date) {
            self.weight = weight
            self.reps = reps
            self.date = date
        }
    }

    /// The highest estimated 1RM ever derived from a rated set.
    nonisolated public struct BestEstimate: Equatable {
        public let value: Double
        public let date: Date

        public init(value: Double, date: Date) {
            self.value = value
            self.date = date
        }
    }

    /// The header tiles' values.
    nonisolated public struct Summary: Equatable {
        public var bestLift: BestLift?
        public var bestEstimate: BestEstimate?
        /// The currently tracked 1RM — main lifts only.
        public var trackedOneRM: Double?
        public var trackedSource: OneRMSource?

        public init(
            bestLift: BestLift? = nil, bestEstimate: BestEstimate? = nil,
            trackedOneRM: Double? = nil, trackedSource: OneRMSource? = nil
        ) {
            self.bestLift = bestLift
            self.bestEstimate = bestEstimate
            self.trackedOneRM = trackedOneRM
            self.trackedSource = trackedSource
        }
    }

    /// One vertex of the tracked-1RM step line. `isChange` marks a real change-point (drawn as a
    /// marker); the start/end anchors that only carry the value across the range are not.
    nonisolated public struct TrackedStep: Equatable {
        public let date: Date
        public let kilograms: Double
        public let source: OneRMSource
        public let isChange: Bool

        public init(date: Date, kilograms: Double, source: OneRMSource, isChange: Bool) {
            self.date = date
            self.kilograms = kilograms
            self.source = source
            self.isChange = isChange
        }
    }

    // MARK: - Points

    /// One performed set tagged with the date of the day it was logged on (the record test's
    /// fallback when the set has no `completedAt`).
    private struct DatedSet {
        let set: LoggedSet
        let dayDate: Date
    }

    /// Everything pooled into one calendar day.
    private struct Bucket {
        var dayIDs: [UUID] = []
        var sets: [DatedSet] = []
    }

    /// Ascending points, one per calendar day the exercise was performed on a completed day.
    /// `increment`/`oneRMIncrement` mirror `WeightUnitPreference`'s effective/1RM steps (as in
    /// `LiftProgression.points`); `calendar` governs the day pooling and the record baseline;
    /// `curves` are the athlete's `LoadCurves` (issue #734) for the e1RM and the record test.
    public static func points(
        for exercise: Exercise,
        allMetrics: [Exercise],
        snapshots: [StrengthSnapshot],
        increment: Double = WeightSuggestion.plateIncrement,
        oneRMIncrement: Double = WeightSuggestion.plateIncrement,
        curves: LoadCurves = .standard,
        calendar: Calendar = .current
    ) -> [Point] {
        points(
            for: exercise, allMetrics: allMetrics,
            sources: RecordSources(snapshots: snapshots, curves: curves, calendar: calendar),
            increment: increment, oneRMIncrement: oneRMIncrement
        )
    }

    /// `points(for:allMetrics:snapshots:…)` with the record test's sources handed in, for a caller
    /// that asks for several exercises in one pass (the trend of every main lift).
    static func points(
        for exercise: Exercise,
        allMetrics: [Exercise],
        sources: RecordSources,
        increment: Double = WeightSuggestion.plateIncrement,
        oneRMIncrement: Double = WeightSuggestion.plateIncrement
    ) -> [Point] {
        let calendar = sources.calendar
        var buckets: [Date: Bucket] = [:]
        for slot in exercise.effectiveHistorySlots {
            guard let day = slot.day, day.status == .completed else { continue }
            let performed = slot.performedSets
            guard !performed.isEmpty else { continue }
            let key = calendar.startOfDay(for: day.date)
            var bucket = buckets[key] ?? Bucket()
            if !bucket.dayIDs.contains(day.id) { bucket.dayIDs.append(day.id) }
            bucket.sets += performed.map { DatedSet(set: $0, dayDate: day.date) }
            buckets[key] = bucket
        }

        let axis = LiftProgression.LiftAxis(
            load: exercise.load, target: exercise.target, curve: sources.curves.curve(for: exercise)
        )
        let context = LiftProgression.RecordContext(
            allMetrics: allMetrics, timeline: sources.timeline, estimate: sources.estimate(for: exercise),
            increment: exercise.resolvedWeightStepKg(global: increment),
            oneRMIncrement: oneRMIncrement, calendar: calendar, testsRecords: sources.testsRecords
        )
        var result = buckets.keys.sorted().compactMap { key -> Point? in
            guard let bucket = buckets[key] else { return nil }
            return makePoint(
                date: key, bucket: bucket, exercise: exercise, axis: axis, context: context
            )
        }

        var best: Double?
        for index in result.indices {
            if let weight = result[index].topWeight { best = max(best ?? weight, weight) }
            result[index].bestWeightToDate = best
        }
        return result
    }

    private static func makePoint(
        date: Date, bucket: Bucket, exercise: Exercise,
        axis: LiftProgression.LiftAxis, context: LiftProgression.RecordContext
    ) -> Point {
        var point = Point(date: date, dayIDs: bucket.dayIDs.sorted { $0.uuidString < $1.uuidString })
        // Pooled order for "first"/"last" (issue #504): by day, then slot, then set — the bucket
        // itself collects slots in no guaranteed order.
        let sets = bucket.sets.sorted { lhs, rhs in
            (lhs.dayDate, lhs.set.exercise?.sortOrder ?? 0, lhs.set.setIndex)
                < (rhs.dayDate, rhs.set.exercise?.sortOrder ?? 0, rhs.set.setIndex)
        }.map(\.set)
        if axis.target == .time {
            point.longestHold = sets.compactMap(\.durationSeconds).filter { $0 > 0 }.max()
            return point
        }
        guard axis.isLoaded else {
            point.maxReps = sets.map(\.reps).filter { $0 > 0 }.max()
            if axis.isAddedWeight, let top = LiftProgression.firstWorkingSet(of: sets, axis: axis), top.weight > 0 {
                point.topAddedWeight = top.weight
                point.topReps = top.reps > 0 ? top.reps : nil
            }
            return point
        }

        if let top = LiftProgression.firstWorkingSet(of: sets, axis: axis) {
            if top.weight > 0 { point.topWeight = top.weight }
            if top.reps > 0 { point.topReps = top.reps }
            if let rpe = top.rpe, rpe > 0 { point.firstWorkingSetRPE = rpe }
        }
        if let rpe = sets.last(where: { ($0.rpe ?? 0) > 0 })?.rpe { point.lastSetRPE = rpe }
        let rated = bucket.sets.compactMap { dated -> (DatedSet, Double)? in
            guard let rpe = dated.set.rpe, rpe > 0 else { return nil }
            return (dated, rpe)
        }
        point.estimatedOneRM = LiftProgression.estimatedOneRM(of: rated.map { ($0.0.set, $0.1) }, curve: axis.curve)
        point.isRecord = rated.contains { dated, rpe in
            LiftProgression.isRecord(
                set: dated.set, rpe: rpe, metric: exercise, fallbackDate: dated.dayDate, context: context
            )
        }
        return point
    }

    // MARK: - Charts

    /// The charts the exercise's axes support: a `.time` target shows the longest hold, bodyweight
    /// reps the max reps, bodyweight + weight leads with the added weight once a day added some
    /// (review 53); loaded reps lead with the logged max and add the estimated 1RM for a main lift
    /// or once any day carries an estimate.
    public static func charts(for exercise: Exercise, points: [Point]) -> [Chart] {
        if exercise.target == .time { return [.longestHold] }
        if exercise.load.isAddedWeight, points.contains(where: { $0.topAddedWeight != nil }) {
            return [.addedWeight, .maxReps]
        }
        guard exercise.isLoaded else { return [.maxReps] }
        var result: [Chart] = [.loggedMax]
        if exercise.kind == .mainLift || points.contains(where: { $0.estimatedOneRM != nil }) {
            result.append(.estimatedOneRM)
        }
        return result
    }

    // MARK: - Summary

    /// The header tiles: heaviest top set (ties → more reps, then earliest), highest estimate
    /// (ties → earliest), and — for a main lift only — the tracked 1RM in force at `now` with its
    /// provenance, resolved the way the 1RM settings row does.
    public static func summary(
        of points: [Point], exercise: Exercise, allMetrics: [Exercise],
        snapshots: [StrengthSnapshot], now: Date = Date()
    ) -> Summary {
        let lifts = points.compactMap { point -> BestLift? in
            guard let weight = point.topWeight else { return nil }
            return BestLift(weight: weight, reps: point.topReps, date: point.date)
        }
        let bestLift = lifts.min { lhs, rhs in
            if lhs.weight != rhs.weight { return lhs.weight > rhs.weight }
            if (lhs.reps ?? 0) != (rhs.reps ?? 0) { return (lhs.reps ?? 0) > (rhs.reps ?? 0) }
            return lhs.date < rhs.date
        }
        let estimates = points.compactMap { point -> BestEstimate? in
            guard let value = point.estimatedOneRM else { return nil }
            return BestEstimate(value: value, date: point.date)
        }
        let bestEstimate = estimates.min { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.date < rhs.date
        }

        var summary = Summary(bestLift: bestLift, bestEstimate: bestEstimate)
        if exercise.kind == .mainLift {
            let snapshot = PhysiologyResolver.snapshot(for: now, in: snapshots)
            if let tracked = OneRepMax.effective(for: exercise, allMetrics: allMetrics, snapshot: snapshot) {
                summary.trackedOneRM = tracked
                summary.trackedSource = snapshot?.oneRMSources[exercise.id] ?? .entered
            }
        }
        return summary
    }

    // MARK: - Tracked-1RM step line

    /// The tracked-1RM step line over `range`: a start anchor carrying the value in effect at
    /// `range.lowerBound` (the latest change at or before it; a change exactly on it is a real
    /// change), every later change inside the range, and an end anchor at `range.upperBound`
    /// carrying the last value. With no change at or before the start, the line begins at the
    /// first change. Empty `changes` (or none within reach) → [].
    nonisolated public static func trackedSteps(
        _ changes: [OneRepMax.OneRepMaxChange], in range: ClosedRange<Date>
    ) -> [TrackedStep] {
        let sorted = changes.sorted { $0.date < $1.date }
        var steps: [TrackedStep] = []
        if let carried = sorted.last(where: { $0.date <= range.lowerBound }) {
            steps.append(TrackedStep(
                date: range.lowerBound, kilograms: carried.kilograms, source: carried.source,
                isChange: carried.date == range.lowerBound
            ))
        }
        for change in sorted where change.date > range.lowerBound && change.date <= range.upperBound {
            steps.append(TrackedStep(
                date: change.date, kilograms: change.kilograms, source: change.source, isChange: true
            ))
        }
        guard let last = steps.last else { return [] }
        if last.date < range.upperBound {
            steps.append(TrackedStep(
                date: range.upperBound, kilograms: last.kilograms, source: last.source, isChange: false
            ))
        }
        return steps
    }

    // MARK: - Axis helpers

    /// The x-axis domain: the dates' span padded by 3% each side (at least one day), so edge
    /// markers aren't clipped; a single date gets ±1 day; no dates → nil.
    nonisolated public static func dateDomain(dates: [Date]) -> ClosedRange<Date>? {
        guard let first = dates.min(), let last = dates.max() else { return nil }
        let day: TimeInterval = 86_400
        let padding = max(last.timeIntervalSince(first) * 0.03, day)
        return first.addingTimeInterval(-padding)...last.addingTimeInterval(padding)
    }

    /// The x-axis domain of a chart that also marks the changes of the tracked 1RM: the sessions'
    /// own (`dateDomain`), reaching on to a change after the last session, so its marker stands
    /// inside the plot as well; no sessions → nil.
    nonisolated public static func trackedDomain(
        sessions: [Date], changes: [OneRepMax.OneRepMaxChange]
    ) -> ClosedRange<Date>? {
        guard let last = sessions.max() else { return nil }
        return dateDomain(dates: sessions + changes.map(\.date).filter { $0 > last })
    }

    /// The point closest to `date` (the chart's drag/tap selection); nil when empty. Points sit
    /// at the start of their calendar day while the chart draws `unit: .day` marks across the
    /// whole bin, so the selection is first snapped to the start of its own day.
    nonisolated public static func nearest(
        to date: Date, in points: [Point], calendar: Calendar = .current
    ) -> Point? {
        let day = calendar.startOfDay(for: date)
        return points.min { lhs, rhs in
            abs(lhs.date.timeIntervalSince(day)) < abs(rhs.date.timeIntervalSince(day))
        }
    }

    /// The days that raised the all-time best top set (issue #724): every point whose
    /// `bestWeightToDate` is above the one before it. The first logged weight sets the baseline
    /// and isn't a new best.
    nonisolated public static func newBests(in points: [Point]) -> [Point] {
        var best: Double?
        var result: [Point] = []
        for point in points.sorted(by: { $0.date < $1.date }) {
            guard let value = point.bestWeightToDate else { continue }
            if let previous = best, value > previous { result.append(point) }
            best = max(best ?? value, value)
        }
        return result
    }

    /// Whether the exercise has any completed session with a performed set — the cheap existence
    /// check (no point building, no record test) for screens that only gate a section on it.
    public static func hasHistory(for exercise: Exercise) -> Bool {
        exercise.effectiveHistorySlots.contains { slot in
            slot.day?.status == .completed && !slot.performedSets.isEmpty
        }
    }
}
