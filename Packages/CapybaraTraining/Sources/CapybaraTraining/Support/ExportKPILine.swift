import Foundation

/// Formats the plan-vs-actual KPI figures as print strings for the block PDF exports (issue
/// #275), fed from `PlanAdherence` — the block-level `Summary` and the per-day `DayBreakdown`.
/// Taking the raw figures (not the `PlanAdherence` structs themselves) keeps this formatter
/// `nonisolated` pure; the report assembler maps `Summary`/`DayBreakdown` onto these arguments.
nonisolated public enum ExportKPILine {

    /// One KPI line's display-ready strings — already formatted, ready to drop straight into a
    /// row.
    public struct Line: Equatable, Sendable {
        public var completion: String
        public var extra: String
        public var reps: String
        public var rpe: String

        public init(completion: String, extra: String, reps: String, rpe: String) {
            self.completion = completion
            self.extra = extra
            self.reps = reps
            self.rpe = rpe
        }
    }

    private static let missing = "—"

    /// - `completion`: whole percent ("87 %"), standard rounding; nil → "—".
    /// - `extra`: the two counts joined with " · ", each "+n" when > 0 and "0" when zero (counts
    ///   are never negative) — e.g. "+1 · +3", "0 · 0".
    /// - `reps`: sets with full reps out of the sets compared, "12/15"
    ///   (`IOSFormat.fullRepsRatio`); nothing compared → "—" (issue #505).
    /// - `rpe`: the deviation in RPE points, "+0.5" (`IOSFormat.signedRPEPoints`); nil → "—".
    public static func format( // swiftlint:disable:this function_parameter_count
        completion: Double?,
        extraExercises: Int,
        extraSets: Int,
        fullRepsSets: Int,
        repsComparedSets: Int,
        rpeDeviation: Double?,
        locale: Locale = .current
    ) -> Line {
        Line(
            completion: completion.map { wholePercent($0, locale: locale) } ?? missing,
            extra: "\(countBadge(extraExercises)) · \(countBadge(extraSets))",
            reps: IOSFormat.fullRepsRatio(fullRepsSets, of: repsComparedSets, locale: locale),
            rpe: rpeDeviation.map { IOSFormat.signedRPEPoints($0, locale: locale) } ?? missing
        )
    }

    /// Locale-aware whole percent, unsigned — plan completion is always 0…1, never "over/under".
    private static func wholePercent(_ fraction: Double, locale: Locale) -> String {
        let percent = Int((fraction * 100).rounded())
        return "\(percent.formatted(.number.locale(locale))) %"
    }

    /// "+3" for a positive count, "0" for none — counts are never negative, so there's no minus
    /// case.
    private static func countBadge(_ count: Int) -> String {
        count > 0 ? "+\(count)" : "0"
    }
}
