import Foundation

/// Parsing for `ValueStepCell`'s inline keypad — extracted so the parsing itself (not just the
/// commit targets it feeds) is unit-testable; the view previously kept these as private methods.
/// A pure move: behaviour is byte-identical to the former `ValueStepCell.parseDecimal`/
/// `parseDuration`.
nonisolated public enum ValueEntryParser {

    /// Comma-or-dot decimal, e.g. "180" → 180, "82,5" → 82.5. `nil` on garbage.
    public static func decimal(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: "."))
    }

    /// "1:30" → 90, "0:05" → 5, bare "45" → 45 (seconds). `nil` on garbage.
    public static func duration(_ text: String) -> Double? {
        let parts = text.split(separator: ":")
        switch parts.count {
        case 1:
            return Double(parts[0])
        case 2:
            guard let minutes = Double(parts[0]), let seconds = Double(parts[1]) else { return nil }
            return minutes * 60 + seconds
        default:
            return nil
        }
    }
}
