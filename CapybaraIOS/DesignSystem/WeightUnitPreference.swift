import SwiftUI
import CapybaraTraining

/// Bundles the athlete's unit preference and the two per-unit weight-step settings into one
/// `DynamicProperty` so every screen that shows or edits a weight reads/writes the same three
/// `@AppStorage` slots without redeclaring them. Storage and every engine stay canonical
/// kilograms (see `UnitSystem`) — this is purely the display/entry-boundary plumbing.
///
/// `weightStepKg` reuses `TrainingSettingsScreen.weightStepStorageKey`/`defaultWeightStepKg` (the
/// key/default that predate pound support) so existing installs keep their kg step untouched;
/// `weightStepLb` is a sibling key seeded with the lb default.
struct WeightUnitPreference: DynamicProperty {
    /// `UserDefaults` key for the persisted unit preference.
    static let unitStorageKey = "unitSystem"
    /// `UserDefaults` key for the persisted lb weight step — mirrors `weightStepStorageKey`.
    static let weightStepLbStorageKey = "weightStepLb"
    static let defaultWeightStepLb = UnitSystem.lb.defaultWeightStep

    @AppStorage(Self.unitStorageKey) var unit: UnitSystem = .kg
    @AppStorage(TrainingSettingsScreen.weightStepStorageKey)
    var weightStepKg = TrainingSettingsScreen.defaultWeightStepKg
    @AppStorage(Self.weightStepLbStorageKey) var weightStepLb = Self.defaultWeightStepLb

    /// The active unit's own stored step, in that unit.
    var stepInUnit: Double {
        switch unit {
        case .kg: weightStepKg
        case .lb: weightStepLb
        }
    }

    /// `stepInUnit` converted to kg — identity for `.kg`. What every stepping call site passes
    /// as `stepKg:` to the package's kg-space engines/model methods.
    var effectiveStepKg: Double {
        unit.toKg(stepInUnit)
    }

    /// The fine kg grid for 1RM PR detection/rounding, from the active unit.
    var oneRMIncrementKg: Double {
        unit.oneRMIncrementKg
    }
}
