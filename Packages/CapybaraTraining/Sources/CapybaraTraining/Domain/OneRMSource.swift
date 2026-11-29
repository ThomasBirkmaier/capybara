import Foundation

/// The provenance of a tracked 1RM value: manually entered vs. an adopted RPE-table projection.
/// String-backed like every persisted domain enum; stored per-exercise, per-snapshot in
/// `StrengthSnapshot.oneRMSourcesData` and read through the typed `StrengthSnapshot.oneRMSources`
/// accessor. A missing entry (including every value recorded before this tag existed) reads as
/// `.entered` — no migration needed.
///
/// This is purely a label/history concern: `WeightSuggestion`/`OneRepMax.effective` keep resolving
/// to the latest tracked value regardless of source, so adopting a projection remains a deliberate
/// act with full effect on future weight suggestions.
nonisolated public enum OneRMSource: String, CaseIterable, Codable, Sendable {
    /// Manually entered in Settings, or the real weight the athlete actually lifted.
    case entered
    /// An e1RM estimate (`OneRepMax.estimated`) adopted from the training-session celebration.
    case projected
    /// The running estimate (`OneRepMaxEstimate`, issue #664) adopted before a training.
    case estimated

    /// The value the Claude export writes: its format knows `entered` and `projected` only, and
    /// an adopted running estimate is an adopted estimate there too.
    public var exported: OneRMSource { self == .estimated ? .projected : self }
}
