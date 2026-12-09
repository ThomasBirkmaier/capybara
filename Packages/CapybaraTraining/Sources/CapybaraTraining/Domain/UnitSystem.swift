import Foundation

/// The athlete's preferred weight unit for display and entry — storage and every engine stay
/// canonical kilograms; this is a pure conversion boundary (see `IOSFormat.weight(_:unit:)`,
/// `IOSFormat.tonnage(_:unit:)`, `WeightUnitPreference` in the app shell). No persisted model
/// carries a unit tag.
nonisolated public enum UnitSystem: String, CaseIterable, Codable, Sendable {
    case kg
    case lb

    /// Exact conversion factor: 1 lb = 0.45359237 kg (international avoirdupois pound).
    public static let kilogramsPerPound = 0.45359237

    /// Review L32: the unit a new install starts with, pounds where the region measures in US
    /// customary units and kilograms everywhere else (gyms in the United Kingdom weigh in
    /// kilograms too).
    public static func startingUnit(for system: Locale.MeasurementSystem) -> UnitSystem {
        system == .us ? .lb : .kg
    }

    /// Converts a canonical kilogram value into this unit.
    public func fromKg(_ kg: Double) -> Double {
        switch self {
        case .kg: kg
        case .lb: kg / Self.kilogramsPerPound
        }
    }

    /// Converts a value expressed in this unit back into canonical kilograms.
    public func toKg(_ value: Double) -> Double {
        switch self {
        case .kg: value
        case .lb: value * Self.kilogramsPerPound
        }
    }

    public var unitLabel: String {
        switch self {
        case .kg: "kg"
        case .lb: "lb"
        }
    }

    /// Weight-step choices offered by the training-settings picker, in the unit itself — kg
    /// values are unchanged from before pound support; lb mirrors common plate increments.
    public var weightStepOptions: [Double] {
        switch self {
        case .kg: [1, 1.25, 2.5, 5]
        case .lb: [1.25, 2.5, 5, 10]
        }
    }

    /// Step choices for one exercise's own weight step (issue #510), in the unit itself —
    /// wider than `weightStepOptions` on both ends: machines move in 0.5/1 kg pins or whole 5 kg
    /// plates. Picked in the log sheet; stored in kg on `Exercise.weightStepKg`.
    public var exerciseWeightStepOptions: [Double] {
        switch self {
        case .kg: [0.5, 1, 1.25, 2.5, 5]
        case .lb: [1, 1.25, 2.5, 5, 10]
        }
    }

    /// Which of `exerciseWeightStepOptions` a step stored in kg reads as in this unit — nil when
    /// unset, non-positive, or off this unit's list (e.g. a kg step viewed after switching to lb).
    /// Tolerant of the kg ↔ lb round trip (5 lb stored as 2.26796… kg reads back as 5).
    public func exerciseWeightStepChoice(forStoredKg kilograms: Double?) -> Double? {
        guard let kilograms, kilograms > 0 else { return nil }
        let value = fromKg(kilograms)
        return exerciseWeightStepOptions.first { abs($0 - value) < 0.001 }
    }

    /// Seed value for a freshly-installed unit's weight-step setting, in the unit itself.
    public var defaultWeightStep: Double {
        switch self {
        case .kg: 2.5
        case .lb: 5
        }
    }

    /// Fine grid (in kg) used for 1RM PR detection and rounding — deliberately finer than the
    /// plate-loadable `weightStepOptions` so a PR estimate isn't missed/rounded away by a coarse
    /// working-weight step. kg keeps the existing 0.5 kg grid; lb uses 2.5 lb expressed in kg.
    public var oneRMIncrementKg: Double {
        switch self {
        case .kg: 0.5
        case .lb: 2.5 * Self.kilogramsPerPound
        }
    }
}
