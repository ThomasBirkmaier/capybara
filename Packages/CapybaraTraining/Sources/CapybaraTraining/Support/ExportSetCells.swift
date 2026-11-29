import Foundation

/// Formats one set row's display cells (reps/weight/RPE) for the block PDF exports (#263's
/// per-day set tables) — replaces the run-length-condensed `PlanActualSetLine`. Pure and
/// unit-aware — weights arrive canonical kilograms and pass through `IOSFormat` into `unit` —
/// kept in the package so it stays headless-testable. Its string literals ("—" for a missing
/// value) are plain, non-localized print output, like the package's other display helpers
/// (`UnitSystem.unitLabel`, `IOSFormat`) — the PDF is fixed-appearance, non-localized.
nonisolated public enum ExportSetCells {

    /// One set row's display-ready cell strings — already unit-converted and formatted, ready
    /// to drop straight into a table cell.
    public struct Cells: Equatable, Sendable {
        public var reps: String
        public var weight: String
        public var rpe: String

        public init(reps: String, weight: String, rpe: String) {
            self.reps = reps
            self.weight = weight
            self.rpe = rpe
        }
    }

    /// How a set's values render: its exercise's target/load shape plus the display unit and
    /// locale. Built once per exercise and shared by that exercise's set rows.
    public struct Context: Equatable, Sendable {
        public var target: SetTarget
        public var load: SetLoad
        public var unit: UnitSystem
        public var locale: Locale

        /// True for a loaded exercise (the barbell-weight column); false for bodyweight and
        /// bodyweight + weight, which render their weight column differently (issue #430).
        public var isLoaded: Bool { load == .loaded }

        public init(target: SetTarget, load: SetLoad, unit: UnitSystem, locale: Locale = .current) {
            self.target = target
            self.load = load
            self.unit = unit
            self.locale = locale
        }

        /// Convenience for callers that only know loaded vs. not: `.loaded` / `.bodyweight`.
        public init(target: SetTarget, isLoaded: Bool, unit: UnitSystem, locale: Locale = .current) {
            self.init(target: target, load: isLoaded ? .loaded : .bodyweight, unit: unit, locale: locale)
        }
    }

    /// Placeholder for a cell with nothing to show.
    private static let missing = "—"

    /// A planned set's cells. Reps column: the rep count ("AMRAP" for an AMRAP row, issue #408),
    /// or the hold time for `.time`-targeted exercises. Weight column: "—" for a non-loaded
    /// exercise; else the suggested range ("120–127.5 kg") when `range` is given (main
    /// lifts/variations, computed from the 1RM); else the manual planned weight when one is set;
    /// else "—" (a main lift with no resolvable 1RM). A band whose ends format identically prints
    /// as the single value (issue #582). Bodyweight + weight (issue #430): "+10 kg"
    /// for an added weight, "BW" when none. RPE column: the formatted RPE, or "—" when unset (0).
    public static func planCells(plan: SetPlan, range: WeightSuggestion.Range?, context: Context) -> Cells {
        let reps = plan.isAMRAP(for: context.target)
            ? "AMRAP"
            : repsText(reps: plan.reps, durationSeconds: plan.durationSeconds, context: context)
        let weight: String
        if context.load == .bodyweightPlus {
            weight = addedWeightText(plan.weight, context: context)
        } else if !context.isLoaded {
            weight = missing
        } else if let range {
            let low = IOSFormat.weight(range.min, unit: context.unit, locale: context.locale)
            let high = IOSFormat.weight(range.max, unit: context.unit, locale: context.locale)
            // A band whose ends round to the same value prints once ("40 kg", not "40–40 kg").
            let band = low == high ? low : "\(low)–\(high)"
            weight = "\(band) \(context.unit.unitLabel)"
        } else if let planWeight = plan.weight, planWeight > 0 {
            weight = weightText(planWeight, context: context)
        } else {
            weight = missing
        }
        let rpe = plan.rpe > 0 ? IOSFormat.rpe(plan.rpe, locale: context.locale) : missing
        return Cells(reps: reps, weight: weight, rpe: rpe)
    }

    /// A logged set's cells from raw measured values (kg-canonical in, display unit out); "—"
    /// for a missing/zero value in each column independently. Reps column shows the hold time
    /// for `.time`-targeted exercises, mirroring `planCells`.
    public static func actualCells(
        reps: Int, rpe: Double?, weight: Double?, durationSeconds: Double?, context: Context
    ) -> Cells {
        let repsCell = repsText(reps: reps, durationSeconds: durationSeconds, context: context)
        let weightCell: String
        if context.load == .bodyweightPlus {
            weightCell = addedWeightText(weight, context: context)
        } else if !context.isLoaded {
            weightCell = missing
        } else if let weight, weight > 0 {
            weightCell = weightText(weight, context: context)
        } else {
            weightCell = missing
        }
        let rpeCell: String
        if let rpe, rpe > 0 {
            rpeCell = IOSFormat.rpe(rpe, locale: context.locale)
        } else {
            rpeCell = missing
        }
        return Cells(reps: repsCell, weight: weightCell, rpe: rpeCell)
    }

    private static func repsText(reps: Int, durationSeconds: Double?, context: Context) -> String {
        context.target == .time ? IOSFormat.hold(durationSeconds ?? 0) : "\(reps)"
    }

    /// "+10 kg" for a positive added weight, "BW" (bodyweight only) for 0/nil.
    private static func addedWeightText(_ kilograms: Double?, context: Context) -> String {
        guard let kilograms, kilograms > 0 else { return "BW" }
        let text = IOSFormat.addedWeight(kilograms, unit: context.unit, locale: context.locale)
        return "\(text) \(context.unit.unitLabel)"
    }

    private static func weightText(_ kilograms: Double, context: Context) -> String {
        "\(IOSFormat.weight(kilograms, unit: context.unit, locale: context.locale)) \(context.unit.unitLabel)"
    }
}
