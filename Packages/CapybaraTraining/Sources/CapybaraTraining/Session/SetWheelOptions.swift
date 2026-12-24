import Foundation

/// The rows of the three wheels in the set-logging sheet (issue #606): weight on the exercise's
/// plate grid, reps, and RPE in half steps. Pure, so the sheet stays a thin view. Every list
/// always holds the current value, even off the grid (a typed or imported weight, a high rep
/// count), so the wheel can show what is staged instead of silently snapping it.
nonisolated public enum SetWheelOptions {
    /// Weights in kg are compared at 4 decimals, the precision `setWeight` stores: fine enough
    /// that a pound value converted to kg and back reads as it was (135 lb, not 134.99, review 24).
    public static func rounded(_ kilograms: Double) -> Double {
        (kilograms * 10_000).rounded() / 10_000
    }

    /// 0 … the ceiling on the grid of `stepKg`, ascending. The ceiling is at least `floorKg`
    /// and, with a current weight, at least 40 steps above it, so a heavy lift never runs out of rows.
    /// A non-positive step falls back to 1 kg so the list stays finite.
    public static func weights(current: Double?, stepKg: Double, floorKg: Double = 300) -> [Double] {
        let step = stepKg > 0 ? stepKg : 1
        let current = current.map { rounded(max(0, $0)) }
        let ceiling = max(floorKg, current.map { $0 + 40 * step } ?? 0)
        let count = Int((ceiling / step + 1e-9).rounded(.down))
        var values = (0...count).map { rounded(Double($0) * step) }
        if let current, !values.contains(current) {
            values.append(current)
            values.sort()
        }
        return values
    }

    /// 0 … max(30, current + 10).
    public static func reps(current: Int) -> [Int] {
        Array(0...max(30, max(0, current) + 10))
    }

    /// The plan day's "Sets" wheel: 1 … max(10, current + 5).
    public static func sets(current: Int) -> [Int] {
        Array(PlanWheelEdit.minSets...max(10, current + 5))
    }

    /// The plan day's reps wheel: a planned set has at least one rep and at most
    /// `PlanEditor.repsRange`'s upper bound (1 … max(30, current + 10), capped there). A current
    /// value outside that range (an unseeded 0) is kept as its own row.
    public static func plannedReps(current: Int) -> [Int] {
        let upper = min(PlanEditor.repsRange.upperBound, max(30, current + 10))
        var values = Array(PlanEditor.repsRange.lowerBound...upper)
        if !values.contains(current) {
            values.append(current)
            values.sort()
        }
        return values
    }

    /// The plan day's hold-time wheel: 0 … max(10 min, current + 5 min) in the editor's 5 s
    /// steps; an off-grid current value is kept as its own row.
    public static func durations(current: Double?) -> [Double] {
        let step = PlanEditor.durationStepSeconds
        let current = current.map { max(0, $0) }
        let ceiling = max(600, (current ?? 0) + 300)
        var values = (0...Int(ceiling / step)).map { Double($0) * step }
        if let current, !values.contains(current) {
            values.append(current)
            values.sort()
        }
        return values
    }

    /// RPE 6 … 10 in half steps. A current value outside that list (0 = no RPE yet, or a
    /// stored off-grid value) is kept as its own row in front or in order.
    public static func rpes(current: Double) -> [Double] {
        var values = Array(stride(from: RPETable.minRPE, through: RPETable.maxRPE, by: 0.5))
        let current = rounded(current)
        if !values.contains(current) {
            values.append(current)
            values.sort()
        }
        return values
    }

    /// Live review K-9: what "Save set" needs before it logs. A weighted set (not bodyweight +
    /// weight) needs a weight, and every reps set needs at least one rep: 0 would store a set
    /// that reads as skipped, or with a weight but no reps. A hold banks its own time, so it
    /// always may.
    public static func canSave(target: SetTarget, load: SetLoad, weight: Double?, reps: Int) -> Bool {
        guard target != .time else { return true }
        if load.recordsWeight && !load.isAddedWeight && (weight ?? 0) <= 0 { return false }
        return reps > 0
    }

    /// Live review K-9: the "Type" field's text as a weight in the active unit — a decimal
    /// comma, a leading "+" (bodyweight + weight) and spaces are accepted. nil for anything that
    /// isn't a finite number ≥ 0, so the sheet can keep "Set" disabled instead of dropping it.
    public static func typedWeight(_ text: String) -> Double? {
        let cleaned = text
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "+", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard let value = Double(cleaned), value.isFinite, value >= 0 else { return nil }
        return value
    }
}
