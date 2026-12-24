import Foundation

/// Compact value formatting for the iOS shell (mirrors TrainingSupport's helpers on the Mac).
nonisolated public enum IOSFormat {

    /// "100", "102.5" — locale-aware (grouping + decimal separator), drops a trailing ".0",
    /// rounds to at most two fraction digits.
    public static func weight(_ value: Double, locale: Locale = .current) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
    }

    /// `weight(_:)`, converting a canonical kilogram value into `unit` first — the display
    /// boundary every weight-showing view goes through so storage/engines stay kg-only.
    public static func weight(_ kilograms: Double, unit: UnitSystem, locale: Locale = .current) -> String {
        weight(unit.fromKg(kilograms), locale: locale)
    }

    /// `weight(_:unit:)` without grouping ("1050", not "1,050"), for a field the athlete edits:
    /// a typed comma reads as the decimal separator (`SetWheelOptions.typedWeight`, review 24).
    public static func editableWeight(_ kilograms: Double, unit: UnitSystem, locale: Locale = .current) -> String {
        unit.fromKg(kilograms).formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(locale))
    }

    /// "+10", "+2.5" — an added weight (issue #430, `SetLoad.bodyweightPlus`): `weight(_:unit:)`
    /// with an explicit "+" so it reads as extra load rather than a barbell weight. Zero renders
    /// "+0"; callers show "BW" for a bodyweight-only set instead.
    public static func addedWeight(_ kilograms: Double, unit: UnitSystem, locale: Locale = .current) -> String {
        "+" + weight(kilograms, unit: unit, locale: locale)
    }

    /// "8", "7.5" — locale-aware, same precision rules as `weight(_:)`.
    public static func rpe(_ value: Double, locale: Locale = .current) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
    }

    /// "12.240" (locale grouping) — whole kilograms, no fraction digits.
    public static func kilograms(_ value: Double, locale: Locale = .current) -> String {
        Int(clampingRounded: value).formatted(.number.locale(locale))
    }

    /// `kilograms(_:)`, converting a canonical kilogram value into `unit` first — the whole-number,
    /// grouped tonnage display boundary (sankey totals, day-row/KPI tonnage).
    public static func tonnage(_ kilograms: Double, unit: UnitSystem, locale: Locale = .current) -> String {
        Self.kilograms(unit.fromKg(kilograms), locale: locale)
    }

    /// "1h 12m" / "45m".
    public static func duration(_ seconds: Double) -> String {
        let total = Int(clampingRounded: seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        return hours > 0 ? "\(hours)h \(minutes)m" : "\(minutes)m"
    }

    /// "1:00" (60s), "1:30" (90s), "0:05" (5s) — the fine-grained `m:ss` a held-time set shows,
    /// as distinct from the coarse `duration(_:)` used for whole-workout elapsed time.
    public static func hold(_ seconds: Double) -> String {
        let total = max(0, Int(clampingRounded: seconds))
        let minutes = total / 60
        let remainingSeconds = total % 60
        return String(format: "%d:%02d", minutes, remainingSeconds)
    }

    /// "12:03" / "1:02:03" — the live training-session stopwatch, shown in the session header
    /// and the minimized-session peek bar. Hours only appear once the session runs past one.
    public static func stopwatch(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let remainingSeconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
            : String(format: "%02d:%02d", minutes, remainingSeconds)
    }

    /// Whole-percent rendering of a signed fraction with an ALWAYS-explicit sign — the plan-vs-
    /// actual badge formatter (issue #274), reused by the export follow-on (#275): +0.08 → "+8 %",
    /// -0.052 → "−5 %". The sign is built explicitly (the typographic minus, U+2212, not Foundation's
    /// plain ASCII hyphen) rather than left to a `FormatStyle` sign strategy — 0 (after rounding)
    /// renders "±0 %" instead of "+0 %", which no sign strategy expresses: zero is neither over
    /// nor under, so it gets its own glyph rather than picking a side.
    public static func signedPercent(_ fraction: Double, locale: Locale = .current) -> String {
        let scaledPercent = (fraction * 100).rounded()
        let magnitude = Int(abs(scaledPercent)).formatted(.number.locale(locale))
        let sign: String
        if scaledPercent > 0 {
            sign = "+"
        } else if scaledPercent < 0 {
            sign = "\u{2212}"
        } else {
            sign = "±"
        }
        return "\(sign)\(magnitude) %"
    }

    /// A signed RPE difference in RPE points with an ALWAYS-explicit sign and at most one fraction
    /// digit (issue #505, plan vs. actual): +0.5 → "+0.5", −0.25 → "−0.3", 1 → "+1", and anything
    /// that rounds to 0 → "±0". Same sign glyphs as `signedPercent`.
    public static func signedRPEPoints(_ points: Double, locale: Locale = .current) -> String {
        let rounded = (points * 10).rounded() / 10
        let magnitude = abs(rounded).formatted(.number.precision(.fractionLength(0...1)).locale(locale))
        let sign: String
        if rounded > 0 {
            sign = "+"
        } else if rounded < 0 {
            sign = "\u{2212}"
        } else {
            return "±0"
        }
        return "\(sign)\(magnitude)"
    }

    /// A change with an always explicit sign and exactly `fractionDigits` digits: 0.02 → "+0.02",
    /// -1 → "−1", and anything that rounds to 0 → "±0". Same sign glyphs as `signedPercent`.
    public static func signedChange(
        _ value: Double, fractionDigits: Int = 0, locale: Locale = .current
    ) -> String {
        let scale = pow(10, Double(fractionDigits))
        let rounded = (value * scale).rounded() / scale
        guard rounded != 0 else { return "±0" }
        let magnitude = abs(rounded)
            .formatted(.number.precision(.fractionLength(fractionDigits)).locale(locale))
        return (rounded > 0 ? "+" : "\u{2212}") + magnitude
    }

    /// "4.5" — hard sets per week (issue #506), at most one fraction digit.
    public static func setsPerWeek(_ value: Double, locale: Locale = .current) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)).locale(locale))
    }

    /// "13.8" — a systemic load (issue #977), always one fraction digit.
    public static func systemicLoad(_ value: Double, locale: Locale = .current) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(locale))
    }

    /// "12/15" — sets that reached their planned reps out of the sets compared (issue #505); "—"
    /// when nothing was compared.
    public static func fullRepsRatio(_ full: Int, of compared: Int, locale: Locale = .current) -> String {
        guard compared > 0 else { return "—" }
        return "\(full.formatted(.number.locale(locale)))/\(compared.formatted(.number.locale(locale)))"
    }

    /// Locale-aware whole percent, unsigned — plan completion is always 0…1, never "over/under"
    /// (issue #274; `PlanActualKPIView`'s tiles).
    public static func wholePercent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()).formatted()) %"
    }

    /// "+3" for a positive count, "0" for none — counts are never negative, so there's no minus
    /// case (issue #274; `PlanActualKPIView`'s extra-work tile and the running block's card).
    public static func countBadge(_ count: Int) -> String {
        count > 0 ? "+\(count)" : "0"
    }
}
