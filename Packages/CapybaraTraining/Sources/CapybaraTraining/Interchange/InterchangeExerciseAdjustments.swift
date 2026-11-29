import Foundation

/// One validated factor change of a plan's `exerciseAdjustments` (issue #603), with the old value
/// for the preview ("Pin Bench × 0.85 → × 0.92").
nonisolated public struct InterchangeFactorChange: Equatable, Sendable {
    public var exerciseId: UUID
    public var name: String
    /// The base main lift's name, when the library knows it.
    public var baseName: String?
    /// The factor before the import; nil when the variation had none.
    public var oldFactor: Double?
    public var newFactor: Double
    public var reason: String

    public init(
        exerciseId: UUID, name: String, baseName: String?, oldFactor: Double?, newFactor: Double, reason: String
    ) {
        self.exerciseId = exerciseId
        self.name = name
        self.baseName = baseName
        self.oldFactor = oldFactor
        self.newFactor = newFactor
        self.reason = reason
    }
}

/// The `exerciseAdjustments` rules, shared by block and week plans (issue #603): only an existing
/// variation with a base, a factor in the editor's range, each exercise once, and a reason. A large
/// or a no-op change only warns.
nonisolated public enum InterchangeExerciseAdjustments {
    /// A change by more than this is suspicious enough to warn about.
    public static let largeChange = 0.15
    /// Two factors closer than this count as the same.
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
            if let warning = changeWarning(from: info.oneRepMaxFactor, to: adjustment.oneRepMaxFactor, path: path) {
                outcome.warnings.append(warning)
            }
            outcome.changes.append(InterchangeFactorChange(
                exerciseId: info.id, name: info.name,
                baseName: info.oneRepMaxBaseExerciseId.flatMap { byID[$0]?.name },
                oldFactor: info.oneRepMaxFactor, newFactor: adjustment.oneRepMaxFactor,
                reason: adjustment.reason.trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        }
        return outcome
    }

    /// The rules for one entry on its own: a variation with a base, a factor in range, a reason.
    private static func entryErrors(
        _ adjustment: InterchangePlan.ExerciseAdjustment, info: InterchangePlanLibrary.ExerciseInfo, path: String
    ) -> [InterchangePlanIssue] {
        var errors: [InterchangePlanIssue] = []
        if info.kind != .variation || info.oneRepMaxBaseExerciseId == nil {
            errors.append(.error(
                .adjustmentNotVariation, path: path,
                "Only a variation with a base main lift has a 1RM factor to adjust."
            ))
        }
        let factor = adjustment.oneRepMaxFactor
        let range = InterchangePlanValidator.Run.factorRange
        if !factor.isFinite || !range.contains(factor) {
            errors.append(.error(
                .invalidVariationFactor, path: path,
                "\"oneRepMaxFactor\" must lie between \(range.lowerBound) and \(range.upperBound)."
            ))
        }
        if adjustment.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append(.error(.adjustmentReasonMissing, path: path, "Give a \"reason\" for the new factor."))
        }
        return errors
    }

    /// A no-op or an unusually large change.
    private static func changeWarning(from old: Double?, to new: Double, path: String) -> InterchangePlanIssue? {
        guard let old else { return nil }
        let delta = abs(new - old)
        if delta < sameFactorTolerance {
            return .warning(
                .adjustmentUnchanged, path: path, "The factor stays at \(text(old)); the entry changes nothing."
            )
        }
        if delta > largeChange + sameFactorTolerance {
            return .warning(
                .adjustmentLargeChange, path: path,
                "The factor moves from \(text(old)) to \(text(new)), by more than \(text(largeChange))."
            )
        }
        return nil
    }

    /// Writes the validated `changes` onto `exercises` (in the importer's context). Throws before
    /// writing anything when one of them is no longer a variation with a base, or its factor changed
    /// since the preview (so an edit made in between is never overwritten).
    @MainActor
    static func apply(_ changes: [InterchangeFactorChange], to exercises: [UUID: Exercise]) throws {
        let targets = try changes.map { change -> (Exercise, Double) in
            guard let exercise = exercises[change.exerciseId],
                  exercise.kind == .variation, exercise.oneRMBaseExerciseId != nil,
                  sameFactor(exercise.oneRMFactor, change.oldFactor)
            else { throw AdjustmentError.changedSincePreview(change.name) }
            return (exercise, change.newFactor)
        }
        for (exercise, factor) in targets {
            exercise.oneRMFactor = factor
        }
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

    /// "0.85" — two decimals, so a stored binary value never prints as 0.8500000000000001.
    static func text(_ factor: Double) -> String {
        String(format: "%.2f", factor)
    }
}
