import Foundation
import SwiftData

/// Explicit dependencies of one live training session's mutating actions: the model context to
/// persist through, the profile's exercise library (for 1RM/suggestion lookups), its strength
/// snapshots, and the user's weight-step setting. Bundling these lets `SessionLogStore` stay a
/// plain, testable type — every call site passes its own `@Query` results and `@AppStorage`
/// value rather than the store reaching for `@Environment`/`@Query` itself.
public struct SessionContext {
    public let context: ModelContext
    public let allMetrics: [Exercise]
    public let snapshots: [StrengthSnapshot]
    public let increment: Double
    /// Fine grid (kg) for 1RM PR detection/rounding — distinct from `increment` (the working-weight
    /// step): defaults to `WeightSuggestion.plateIncrement` so existing call sites/tests are
    /// unaffected; the app shell passes the active unit's `oneRMIncrementKg` (see `UnitSystem`).
    public let oneRMIncrement: Double
    /// The athlete's load curves (issue #734), learned once when the session screen opens
    /// (`LoadCurves.learned(from:)`): the suggestions and the record test read them. The chart by
    /// default.
    public let curves: LoadCurves

    public init(
        context: ModelContext, allMetrics: [Exercise], snapshots: [StrengthSnapshot],
        increment: Double, oneRMIncrement: Double = WeightSuggestion.plateIncrement,
        curves: LoadCurves = .standard
    ) {
        self.context = context
        self.allMetrics = allMetrics
        self.snapshots = snapshots
        self.increment = increment
        self.oneRMIncrement = oneRMIncrement
        self.curves = curves
    }
}
