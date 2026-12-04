import Foundation

/// `newExercises` rules: the same constraints the exercise editor (`ExerciseEditScreen`) enforces
/// before it saves a custom exercise.
extension InterchangePlanValidator.Run {
    /// A variation's factor range — the exercise editor's stepper range.
    nonisolated static let factorRange: ClosedRange<Double> = 0.3...1.5
    /// Muscle shares must sum to 1 within this tolerance.
    nonisolated static let shareSumTolerance = 0.01
    /// Issue #862: an exercise's systemic load per hard set, the catalog rubric's range.
    nonisolated static let systemicLoadRange: ClosedRange<Double> = 0.05...1.0

    /// Issue #862: what is wrong with `shares` (unknown slug, a share ≤ 0, a sum other than 1),
    /// shared by `newExercises` and `exerciseAdjustments`. Empty shares have no problem here.
    nonisolated static func muscleShareProblems(_ shares: [String: Double]) -> [String] {
        guard !shares.isEmpty else { return [] }
        var problems: [String] = []
        let unknown = shares.keys.filter { MuscleGroup(rawValue: $0) == nil }.sorted()
        if !unknown.isEmpty {
            let valid = MuscleGroup.allCases.map(\.rawValue).joined(separator: ", ")
            problems.append("Unknown muscle group \(unknown.joined(separator: ", ")) — valid: \(valid).")
        }
        if shares.values.contains(where: { !$0.isFinite || $0 <= 0 }) {
            problems.append("Every muscle share must be greater than 0.")
        }
        let sum = shares.values.reduce(0, +)
        if abs(sum - 1) > shareSumTolerance {
            problems.append("Muscle shares must add up to 1, found \(sum).")
        }
        return problems
    }

    /// Issue #862: what is wrong with a systemic load for an exercise of `kind`, or nil.
    nonisolated static func systemicLoadProblem(_ load: Double, kind: ExerciseKind) -> String? {
        guard Strain.bearsStrain(kind) else {
            return "Only a lifting exercise (main lift, variation, accessory) has a \"systemicLoad\"."
        }
        guard load.isFinite, systemicLoadRange.contains(load) else {
            return "\"systemicLoad\" must lie between \(systemicLoadRange.lowerBound) and "
                + "\(systemicLoadRange.upperBound)."
        }
        return nil
    }

    nonisolated mutating func checkNewExercises() {
        let declared = plan.newExercises ?? []
        // Pass 1: keys and resolved axes, so a variation can find a base declared after it.
        var seenKeys: Set<String> = []
        var seenNames: Set<String> = []
        for (index, exercise) in declared.enumerated() {
            let path = InterchangePlanPath.join("newExercises[\(index)]", exercise.name)
            let key = exercise.key.trimmingCharacters(in: .whitespacesAndNewlines)
            if key.isEmpty || key != exercise.key {
                error(.invalidNewExerciseKey, path, "\"key\" must be non-empty and carry no surrounding spaces.")
            }
            if seenKeys.contains(exercise.key) {
                error(.duplicateNewExerciseKey, path, "The key \"\(exercise.key)\" is used twice.")
            }
            seenKeys.insert(exercise.key)

            let name = InterchangePlanLibrary.normalizedName(exercise.name)
            if name.isEmpty {
                error(.emptyExerciseName, path, "The exercise needs a name.")
            } else if let existing = library.exercise(named: exercise.name) {
                error(
                    .duplicateExerciseName, path,
                    "An exercise named \"\(existing.name)\" already exists — reference it with "
                        + "\"exerciseId\": \"\(existing.id.uuidString)\" instead."
                )
            } else if seenNames.contains(name) {
                error(.duplicateExerciseName, path, "Two new exercises share this name.")
            }
            seenNames.insert(name)

            let target = exercise.target ?? SetTarget.default(for: exercise.kind)
            let load = exercise.load ?? SetLoad.default(for: exercise.kind)
            let lift: InterchangeExerciseReference? = switch exercise.kind {
            case .mainLift: .new(exercise.key)
            case .variation:
                InterchangeExerciseReference(
                    exerciseId: exercise.oneRepMaxBaseExerciseId, newExerciseKey: exercise.oneRepMaxBaseNewExerciseKey
                )
            case .accessory, .warmUp, .mobility, .stretch, .rehab: nil
            }
            newExercises[exercise.key] = InterchangePlanValidator.ResolvedExercise(
                name: exercise.name, kind: exercise.kind, target: target, load: load,
                // A new variation always gets a base (or an error below), so it plans like one.
                plansAgainstOneRepMax: exercise.kind == .mainLift || exercise.kind == .variation,
                oneRepMaxLift: lift
            )
        }
        // Pass 2: per-exercise definition rules.
        for (index, exercise) in declared.enumerated() {
            checkDefinition(exercise, path: InterchangePlanPath.join("newExercises[\(index)]", exercise.name))
        }
    }

    nonisolated private mutating func checkDefinition(_ exercise: InterchangePlan.NewExercise, path: String) {
        let target = exercise.target ?? SetTarget.default(for: exercise.kind)
        let load = exercise.load ?? SetLoad.default(for: exercise.kind)
        if target == .time && load.recordsWeight {
            error(
                .unsupportedCombination, path,
                "Timed sets with weight (\"time\" + \"\(load.rawValue)\") aren't supported — "
                    + "use \"reps\", or \"bodyweight\" load."
            )
        }
        checkMuscleShares(exercise.muscleShares ?? [:], path: path)
        if let load = exercise.systemicLoad, let problem = Self.systemicLoadProblem(load, kind: exercise.kind) {
            error(.invalidSystemicLoad, path, problem)
        }
        checkResemblance(exercise, path: path)
        if let category = exercise.categoryName, !library.hasCategory(named: category) {
            warning(
                .unknownCategory, path,
                "No library category named \"\(category)\" — the exercise is created without a category."
            )
        }
        if exercise.kind == .variation {
            checkVariationBase(exercise, path: path)
        } else if exercise.oneRepMaxBaseExerciseId != nil || exercise.oneRepMaxBaseNewExerciseKey != nil
                    || exercise.oneRepMaxFactor != nil {
            error(.baseOnNonVariation, path, "Only a \"variation\" has a base exercise and factor.")
        }
    }

    /// Issue #862: a new exercise that may already be in the library under another name, and a
    /// new lifting exercise without muscle shares (it then counts for no muscle and can't be
    /// compared). Warnings only: Claude decides whether it really is a new movement.
    nonisolated private mutating func checkResemblance(_ exercise: InterchangePlan.NewExercise, path: String) {
        let shares = exercise.muscleShares ?? [:]
        if shares.isEmpty && Strain.bearsStrain(exercise.kind) {
            warning(
                .missingMuscleShares, path,
                "No \"muscleShares\" — the exercise counts for no muscle group. Give its shares (summing to 1)."
            )
        }
        // An exact name already has its error.
        guard library.exercise(named: exercise.name) == nil else { return }
        let lookAlikes = ExerciseSimilarity.lookAlikes(
            name: exercise.name, kind: exercise.kind, muscleShares: shares, in: library.exercises,
            baseLiftId: exercise.kind == .variation ? exercise.oneRepMaxBaseExerciseId : nil
        )
        guard !lookAlikes.isEmpty else { return }
        let named = lookAlikes.map { "\"\($0.name)\" (\($0.id.uuidString))" }.joined(separator: ", ")
        warning(
            .similarExercise, path,
            "Similar exercises are already in the library: \(named). If one is the same movement, "
                + "reference it with \"exerciseId\" instead of creating a new exercise."
        )
    }

    nonisolated private mutating func checkMuscleShares(_ shares: [String: Double], path: String) {
        for problem in Self.muscleShareProblems(shares) {
            error(.invalidMuscleShares, path, problem)
        }
    }

    nonisolated private mutating func checkVariationBase(_ exercise: InterchangePlan.NewExercise, path: String) {
        switch InterchangeExerciseReference(
            exerciseId: exercise.oneRepMaxBaseExerciseId, newExerciseKey: exercise.oneRepMaxBaseNewExerciseKey
        ) {
        case nil:
            error(
                .invalidVariationBase, path,
                "A variation needs exactly one of \"oneRepMaxBaseExerciseId\" and \"oneRepMaxBaseNewExerciseKey\"."
            )
        case .existing(let id)?:
            if library.exercise(id: id)?.kind != .mainLift {
                error(.invalidVariationBase, path, "The base \(id.uuidString) is not a main lift in the library.")
                dropOneRepMaxLift(of: exercise.key)
            }
        case .new(let key)?:
            if newExercises[key]?.kind != .mainLift {
                error(.invalidVariationBase, path, "The base \"\(key)\" is not a main lift among \"newExercises\".")
                dropOneRepMaxLift(of: exercise.key)
            }
        }
        guard let factor = exercise.oneRepMaxFactor else {
            error(.invalidVariationFactor, path, "A variation needs \"oneRepMaxFactor\".")
            return
        }
        if !Self.factorRange.contains(factor) {
            error(
                .invalidVariationFactor, path,
                "\"oneRepMaxFactor\" must lie between \(Self.factorRange.lowerBound) and "
                    + "\(Self.factorRange.upperBound)."
            )
        }
    }

    /// An invalid base already has its error; planning against it would only add a misleading
    /// "missing 1RM" error for a lift that isn't the variation's base.
    nonisolated private mutating func dropOneRepMaxLift(of key: String) {
        newExercises[key]?.oneRepMaxLift = nil
    }
}
