import Foundation

/// One validated entry of a plan's `exerciseAdjustments`, with the old values for the preview
/// ("Pin Bench × 0.85 → × 0.92"): a variation's 1RM factor (issue #603) and, since issue #862, an
/// exercise's systemic load per hard set and its muscle shares. A nil new value leaves that part
/// alone.
nonisolated public struct InterchangeFactorChange: Equatable, Sendable {
    public var exerciseId: UUID
    public var name: String
    /// The base main lift's name, when the library knows it.
    public var baseName: String?
    /// The factor before the import; nil when the variation had none.
    public var oldFactor: Double?
    public var newFactor: Double?
    /// Issue #862: the resolved systemic load before the import (own, base's or kind default).
    public var oldSystemicLoad: Double?
    public var newSystemicLoad: Double?
    /// Issue #862: the muscle shares before the import; empty when unassigned.
    public var oldMuscleShares: [String: Double]
    public var newMuscleShares: [String: Double]?
    public var reason: String

    public init(
        exerciseId: UUID, name: String, baseName: String?, oldFactor: Double?, newFactor: Double?,
        oldSystemicLoad: Double? = nil, newSystemicLoad: Double? = nil,
        oldMuscleShares: [String: Double] = [:], newMuscleShares: [String: Double]? = nil, reason: String
    ) {
        self.exerciseId = exerciseId
        self.name = name
        self.baseName = baseName
        self.oldFactor = oldFactor
        self.newFactor = newFactor
        self.oldSystemicLoad = oldSystemicLoad
        self.newSystemicLoad = newSystemicLoad
        self.oldMuscleShares = oldMuscleShares
        self.newMuscleShares = newMuscleShares
        self.reason = reason
    }
}

/// The `exerciseAdjustments` rules, shared by block and week plans and revisions (issue #603,
/// #862): an existing exercise, each once, with a reason and at least one new value — a factor
/// only for a variation with a base and in the editor's range, a systemic load only for a lifting
/// kind and within 0.05 … 1.0, muscle shares by the `newExercises` rules. A large or a no-op change
/// only warns.
nonisolated public enum InterchangeExerciseAdjustments {
    /// A factor change by more than this is suspicious enough to warn about.
    public static let largeChange = 0.15
    /// Issue #862: a systemic load change by more than this (three rubric steps) warns too.
    public static let largeSystemicLoadChange = 0.3
    /// Two factors (or loads, or shares) closer than this count as the same.
    static let sameFactorTolerance = 0.0005

    nonisolated public struct Outcome: Equatable, Sendable {
        public var changes: [InterchangeFactorChange] = []
        public var errors: [InterchangePlanIssue] = []
        public var warnings: [InterchangePlanIssue] = []
    }

    public static func check(
        _ adjustments: [InterchangePlan.ExerciseAdjustment], exercises: [InterchangePlanLibrary.ExerciseInfo]
    ) -> Outcome {
        var outcome = Outcome()
        let byID = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<UUID>()
        for (index, adjustment) in adjustments.enumerated() {
            let base = "exerciseAdjustments[\(index)]"
            guard let info = byID[adjustment.exerciseId] else {
                outcome.errors.append(.error(
                    .unknownExercise, path: base,
                    "No exercise with id \(adjustment.exerciseId.uuidString) in the library — "
                        + "use an id from the export."
                ))
                continue
            }
            let path = InterchangePlanPath.join(base, info.name)
            var errors = entryErrors(adjustment, info: info, path: path)
            if !seen.insert(adjustment.exerciseId).inserted {
                errors.append(.error(.duplicateAdjustment, path: path, "This exercise is adjusted more than once."))
            }
            outcome.errors += errors
            guard errors.isEmpty else { continue }
            outcome.warnings += changeWarnings(adjustment, info: info, path: path)
            outcome.changes.append(InterchangeFactorChange(
                exerciseId: info.id, name: info.name,
                baseName: info.oneRepMaxBaseExerciseId.flatMap { byID[$0]?.name },
                oldFactor: info.oneRepMaxFactor, newFactor: adjustment.oneRepMaxFactor,
                oldSystemicLoad: info.systemicLoad, newSystemicLoad: adjustment.systemicLoad,
                oldMuscleShares: info.muscleShares, newMuscleShares: adjustment.muscleShares,
                reason: adjustment.reason.trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        }
        return outcome
    }

    /// The rules for one entry on its own: at least one new value, each valid for this exercise,
    /// and a reason.
    private static func entryErrors(
        _ adjustment: InterchangePlan.ExerciseAdjustment, info: InterchangePlanLibrary.ExerciseInfo, path: String
    ) -> [InterchangePlanIssue] {
        var errors: [InterchangePlanIssue] = []
        if adjustment.oneRepMaxFactor == nil && adjustment.systemicLoad == nil && adjustment.muscleShares == nil {
            errors.append(.error(
                .adjustmentEmpty, path: path,
                "Give at least one of \"oneRepMaxFactor\", \"systemicLoad\" or \"muscleShares\"."
            ))
        }
        if let factor = adjustment.oneRepMaxFactor {
            errors += factorErrors(factor, info: info, path: path)
        }
        if let load = adjustment.systemicLoad,
           let problem = InterchangePlanValidator.Run.systemicLoadProblem(load, kind: info.kind) {
            errors.append(.error(.invalidSystemicLoad, path: path, problem))
        }
        if let shares = adjustment.muscleShares {
            let problems = shares.isEmpty
                ? ["Give at least one muscle share."]
                : InterchangePlanValidator.Run.muscleShareProblems(shares)
            errors += problems.map { .error(.invalidMuscleShares, path: path, $0) }
        }
        if adjustment.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append(.error(.adjustmentReasonMissing, path: path, "Give a \"reason\" for the change."))
        }
        return errors
    }

    /// A factor needs a variation with a base and a value in the editor's range.
    private static func factorErrors(
        _ factor: Double, info: InterchangePlanLibrary.ExerciseInfo, path: String
    ) -> [InterchangePlanIssue] {
        var errors: [InterchangePlanIssue] = []
        if info.kind != .variation || info.oneRepMaxBaseExerciseId == nil {
            errors.append(.error(
                .adjustmentNotVariation, path: path,
                "Only a variation with a base main lift has a 1RM factor to adjust."
            ))
        }
        let range = InterchangePlanValidator.Run.factorRange
        if !factor.isFinite || !range.contains(factor) {
            errors.append(.error(
                .invalidVariationFactor, path: path,
                "\"oneRepMaxFactor\" must lie between \(range.lowerBound) and \(range.upperBound)."
            ))
        }
        return errors
    }

    /// No-op values and unusually large moves, per part of the entry.
    private static func changeWarnings(
        _ adjustment: InterchangePlan.ExerciseAdjustment, info: InterchangePlanLibrary.ExerciseInfo, path: String
    ) -> [InterchangePlanIssue] {
        var warnings: [InterchangePlanIssue] = []
        if let new = adjustment.oneRepMaxFactor, let old = info.oneRepMaxFactor,
           let warning = moveWarning("factor", from: old, to: new, large: largeChange, path: path) {
            warnings.append(warning)
        }
        if let new = adjustment.systemicLoad, let old = info.systemicLoad,
           let warning = moveWarning(
               "systemic load", from: old, to: new, large: largeSystemicLoadChange, path: path
           ) {
            warnings.append(warning)
        }
        if let new = adjustment.muscleShares, sameShares(info.muscleShares, new) {
            warnings.append(.warning(
                .adjustmentUnchanged, path: path, "The muscle shares stay as they are; they change nothing."
            ))
        }
        return warnings
    }

    /// A value that stays the same, or moves by more than `large`.
    private static func moveWarning(
        _ what: String, from old: Double, to new: Double, large: Double, path: String
    ) -> InterchangePlanIssue? {
        let delta = abs(new - old)
        if delta < sameFactorTolerance {
            return .warning(
                .adjustmentUnchanged, path: path, "The \(what) stays at \(text(old)); it changes nothing."
            )
        }
        if delta > large + sameFactorTolerance {
            return .warning(
                .adjustmentLargeChange, path: path,
                "The \(what) moves from \(text(old)) to \(text(new)), by more than \(text(large))."
            )
        }
        return nil
    }

    /// Writes the validated `changes` onto `exercises` (in the importer's context; all of the
    /// profile's exercises, so a variation's inherited systemic load resolves). Throws before
    /// writing anything when one of them no longer takes a value it changes, or that value changed
    /// since the preview (so an edit made in between is never overwritten).
    @MainActor
    static func apply(_ changes: [InterchangeFactorChange], to exercises: [UUID: Exercise]) throws {
        let all = Array(exercises.values)
        let targets = try changes.map { change -> (Exercise, InterchangeFactorChange) in
            guard let exercise = exercises[change.exerciseId], stillFits(change, exercise: exercise, all: all)
            else { throw AdjustmentError.changedSincePreview(change.name) }
            return (exercise, change)
        }
        for (exercise, change) in targets {
            if let factor = change.newFactor { exercise.oneRMFactor = factor }
            if let load = change.newSystemicLoad { exercise.strainFactor = load }
            if let shares = change.newMuscleShares { exercise.muscleSharesBySlug = shares }
        }
    }

    /// True while every part `change` sets still holds the value the preview showed.
    @MainActor
    private static func stillFits(_ change: InterchangeFactorChange, exercise: Exercise, all: [Exercise]) -> Bool {
        if change.newFactor != nil,
           exercise.kind != .variation || exercise.oneRMBaseExerciseId == nil
            || !sameFactor(exercise.oneRMFactor, change.oldFactor) {
            return false
        }
        if change.newSystemicLoad != nil,
           !Strain.bearsStrain(exercise.kind)
            || !sameFactor(Strain.effectiveFactor(for: exercise, allMetrics: all), change.oldSystemicLoad) {
            return false
        }
        if change.newMuscleShares != nil, !sameShares(exercise.muscleSharesBySlug, change.oldMuscleShares) {
            return false
        }
        return true
    }

    nonisolated enum AdjustmentError: Error, Equatable {
        case changedSincePreview(String)
    }

    private static func sameFactor(_ lhs: Double?, _ rhs: Double?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): true
        case let (left?, right?): abs(left - right) < sameFactorTolerance
        default: false
        }
    }

    /// The same muscle groups with the same shares, within the factor tolerance.
    static func sameShares(_ lhs: [String: Double], _ rhs: [String: Double]) -> Bool {
        Set(lhs.keys) == Set(rhs.keys) && lhs.allSatisfy { key, value in sameFactor(value, rhs[key]) }
    }

    /// "0.85" — two decimals, so a stored binary value never prints as 0.8500000000000001.
    static func text(_ factor: Double) -> String {
        String(format: "%.2f", factor)
    }
}
