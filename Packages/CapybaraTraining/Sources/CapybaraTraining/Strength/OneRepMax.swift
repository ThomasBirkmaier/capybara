import Foundation

/// Resolves the *effective* 1RM of an exercise from a strength snapshot.
///
/// - Main lifts carry their own versioned value in `StrengthSnapshot.oneRepMaxes`.
/// - Variations derive theirs from a base exercise: base 1RM × `oneRMFactor` — single level
///   only (the base must have its own 1RM in the snapshot; a variation pointing at another
///   variation resolves to nil rather than walking a chain).
///
/// The pure queries below are `nonisolated` — they read `@Model` objects through nonisolated
/// accessors and the maths itself is trivial — while `record`/`removeChangePoint`
/// (`OneRepMax+Mutations.swift`) stay MainActor since they take a `ModelContext`. Split across
/// three files: this one holds the pure queries, `OneRepMax+Mutations.swift` the writers, and
/// `OneRepMax+History.swift` the settings 1RM change-point list.
public enum OneRepMax {

    /// One point in an exercise's own-1RM history: the value became `kilograms` on `date`,
    /// entered manually or adopted as a projection (`source`).
    nonisolated public struct OneRepMaxChange: Codable, Sendable, Equatable, Identifiable {
        public var date: Date
        public var kilograms: Double
        public var source: OneRMSource
        public var id: Date { date }

        public init(date: Date, kilograms: Double, source: OneRMSource = .entered) {
            self.date = date
            self.kilograms = kilograms
            self.source = source
        }
    }

    /// The effective 1RM (kg) of `metric` under `snapshot`, or nil when neither an own value
    /// nor a resolvable base × factor exists.
    nonisolated public static func effective(
        for metric: Exercise,
        allMetrics: [Exercise],
        snapshot: StrengthSnapshot?
    ) -> Double? {
        guard let snapshot else { return nil }
        if let own = snapshot.oneRepMaxes[metric.id] {
            return own
        }
        guard let baseId = metric.oneRMBaseExerciseId,
              let factor = metric.oneRMFactor, factor > 0,
              allMetrics.contains(where: { $0.id == baseId }),
              let base = snapshot.oneRepMaxes[baseId]
        else { return nil }
        return base * factor
    }

    /// The effective 1RM of `metric` for a training day in `block`, preferring the 1RMs the block
    /// froze at creation (`TrainingBlock.plannedOneRepMaxes`) so a later change never re-scales a
    /// running block. Falls back **per metric** to `snapshot` when the block has no pin, or the
    /// pin doesn't cover this metric (e.g. a main lift added to the block afterwards).
    ///
    /// Takes the already-resolved governing `snapshot` rather than a date + the full snapshot
    /// array, so a caller looping over many rows for the same day/date resolves it once
    /// (`PhysiologyResolver.snapshot(for:in:)`) instead of on every call.
    nonisolated public static func effective(
        for metric: Exercise,
        allMetrics: [Exercise],
        block: TrainingBlock?,
        snapshot: StrengthSnapshot?
    ) -> Double? {
        if let baked = block?.plannedOneRepMaxes, !baked.isEmpty {
            if let own = baked[metric.id] { return own }
            if let baseId = metric.oneRMBaseExerciseId,
               let factor = metric.oneRMFactor, factor > 0,
               allMetrics.contains(where: { $0.id == baseId }),
               let base = baked[baseId] {
                return base * factor
            }
            // Metric not in the block's frozen set → fall through to snapshot resolution.
        }
        return effective(for: metric, allMetrics: allMetrics, snapshot: snapshot)
    }

    /// Convenience overload resolving the governing snapshot from `date`/`snapshots` before
    /// delegating to `effective(for:allMetrics:block:snapshot:)`. Prefer the snapshot-based
    /// overload directly when calling this in a loop over multiple rows for the same date — it
    /// lets the caller resolve the snapshot once for the whole batch instead of once per row.
    nonisolated public static func effective(
        for metric: Exercise,
        allMetrics: [Exercise],
        block: TrainingBlock?,
        date: Date,
        snapshots: [StrengthSnapshot]
    ) -> Double? {
        effective(
            for: metric, allMetrics: allMetrics, block: block,
            snapshot: PhysiologyResolver.snapshot(for: date, in: snapshots)
        )
    }

    /// Estimated 1RM implied by a completed set: `weight ÷ %1RM(reps, RPE)` — the inverse of the
    /// `RPETable`/`WeightSuggestion` planning direction, so a set logged at a lower RPE than planned
    /// implies a higher max. `curve` is the lift's `LoadCurve` (issue #734; the chart by default).
    /// Returns nil for unusable inputs.
    nonisolated public static func estimated(
        weight: Double, reps: Int, rpe: Double, curve: LoadCurve = .standard
    ) -> Double? {
        guard weight > 0, reps > 0 else { return nil }
        let fraction = curve.fraction(reps: reps, rpe: rpe)
        guard fraction > 0 else { return nil }
        return weight / fraction
    }

    /// The lowest logged RPE a set may carry to feed an estimated 1RM (issue #503). Easier sets sit
    /// far from failure, where the RPE read itself is the least reliable, and `RPETable` clamps
    /// anything under RPE 6 to 6 silently.
    nonisolated public static let reliableEstimateMinimumRPE = 7.0

    /// The most reps a set may carry to feed an estimated 1RM (issue #503). Longer sets push the
    /// reps-to-failure into the part of `RPETable` that is extrapolated rather than charted, and
    /// overestimate the max.
    nonisolated public static let reliableEstimateMaximumReps = 8

    /// The one rule (issue #503) deciding whether a performed set says enough about the max to
    /// feed an estimated 1RM: RPE ≥ `reliableEstimateMinimumRPE` and 1 to
    /// `reliableEstimateMaximumReps` reps. Gates the e1RM read in the block and exercise history
    /// (`LiftProgression.estimatedOneRM(of:)`) and every record test (`newRecord`), so the chart,
    /// the ★ and the in-session celebration never disagree about which sets count.
    nonisolated public static func isReliableEstimate(reps: Int, rpe: Double) -> Bool {
        reps > 0 && reps <= reliableEstimateMaximumReps && rpe >= reliableEstimateMinimumRPE
    }

    /// Whether the exercise should take the main-lift path in `ProgressionGenerator`
    /// (RIR/RPE-based progression instead of absolute kg on the manual weight): true for real
    /// main lifts AND for variations, whose targets are also 1RM-derived.
    nonisolated public static func treatAsMainLift(_ metric: Exercise?) -> Bool {
        guard let metric else { return false }
        return metric.kind == .mainLift || metric.oneRMBaseExerciseId != nil
    }

    /// Whether the exercise carries an **own** recorded 1RM value in any snapshot — real data
    /// that would be orphaned if the exercise were deleted. Variations (which only *derive* a
    /// value from a base × factor) and main lifts not yet given a value both return false.
    /// Drives the deletion guard in the exercise library.
    nonisolated public static func hasOwnValue(
        for exerciseId: UUID,
        snapshots: [StrengthSnapshot]
    ) -> Bool {
        snapshots.contains { $0.oneRepMaxes[exerciseId] != nil }
    }

    // swiftlint:disable function_parameter_count
    /// Whether a logged weight/reps/RPE beats `current` (the athlete's tracked max at the time)
    /// by enough to count as a new record — the pure predicate behind
    /// `SessionLogStore.detectNewOneRM` (the in-session PR prompt) and `LiftProgression`'s ★
    /// annotation (issue #416), extracted so both apply the exact same test. Returns nil when it
    /// isn't a record, else the new 1RM rounded to `oneRMIncrement`. A set failing
    /// `isReliableEstimate` (under RPE 7, or more than 8 reps) is never a record (issue #503).
    /// Both callers usually agree on whether a given set is a record; `LiftProgression.recordBaseline`'s doc comment names the
    /// one known gap (two same-calendar-day sessions), which lives in how each caller resolves
    /// `current`, not in this test itself.
    ///
    /// This is the half of the record test that reads one 1RM. Every caller goes through the
    /// overload taking a `OneRepMaxEstimate.RecordBar` (issues #704, #708): where a running
    /// estimate exists, the set must also lie above its upper edge, and after an adopted
    /// estimate the baseline is the best of the last six weeks.
    ///
    /// A set is a record when it exceeds the weight `current` would have prescribed for the
    /// logged reps/RPE, quantized to the same working-weight grid (`increment`) the suggestion
    /// itself was rounded to — comparing like with like, rather than inverting an already-rounded
    /// weight back through the much finer `oneRMIncrement` (issue #350: that inversion amplified
    /// a rounded-up suggestion into a false implied-1RM gain).
    ///
    /// The parameter list is deliberately flat rather than grouped into a context struct —
    /// mirrors `SessionSuggestions.range`'s own six-parameter overload for the same reason: every
    /// input is an explicit, independent value with no natural grouping.
    ///
    /// `curve` (issue #734) reads both directions, the implied 1RM and the prescribed weight,
    /// so a set is measured against the weight the suggestion itself showed.
    nonisolated public static func newRecord(
        weight: Double, reps: Int, rpe: Double, current: Double,
        increment: Double, oneRMIncrement: Double, curve: LoadCurve = .standard
    ) -> Double? {
        guard isReliableEstimate(reps: reps, rpe: rpe),
              let estimate = estimated(weight: weight, reps: reps, rpe: rpe, curve: curve),
              estimate >= current + oneRMIncrement
        else { return nil }
        // The weight `current` would have prescribed for these exact reps/RPE, rounded to the
        // athlete's own working-weight grid — the identical quantization `suggestion(...)` applies
        // via `WeightSuggestion.range`. A logged weight at or below this was not a record even if
        // the finer-grained 1RM estimate technically cleared `oneRMIncrement` above.
        let prescribed = WeightSuggestion.rounded(
            WeightSuggestion.midpoint(oneRM: current, reps: reps, targetRPE: rpe, curve: curve),
            to: increment
        )
        guard weight > prescribed else { return nil }
        let rounded = WeightSuggestion.rounded(estimate, to: oneRMIncrement)
        guard rounded > current else { return nil }
        return rounded
    }

    /// The whole record test: `newRecord` against the bar's baseline, and the set stands out
    /// above the bar's ceiling (`OneRepMaxEstimate.standsOut`). What the session, the ★ and the
    /// weekly-sheet import call, each with the bar of the set's day. Reads the bar's curve.
    nonisolated public static func newRecord(
        weight: Double, reps: Int, rpe: Double, bar: OneRepMaxEstimate.RecordBar,
        increment: Double, oneRMIncrement: Double
    ) -> Double? {
        guard OneRepMaxEstimate.standsOut(
            weight: weight, reps: reps, rpe: rpe, above: bar.ceiling, curve: bar.curve
        ) else { return nil }
        return newRecord(
            weight: weight, reps: reps, rpe: rpe, current: bar.baseline,
            increment: increment, oneRMIncrement: oneRMIncrement, curve: bar.curve
        )
    }
    // swiftlint:enable function_parameter_count
}
