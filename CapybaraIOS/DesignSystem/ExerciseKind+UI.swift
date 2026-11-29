import SwiftUI
import CapybaraTraining

/// iOS presentation of the domain `ExerciseKind`: the localized label the exercise editor and
/// library show, plus the SF Symbol and tint the exercise cards and picker use. Presentation only
/// — the package stays UI-free (mirrors `MuscleGroup+UI`).
extension ExerciseKind {
    var displayName: String {
        switch self {
        case .mainLift:  String(localized: "Main lift")
        case .variation: String(localized: "Variation")
        case .accessory: String(localized: "Accessory")
        case .warmUp:    String(localized: "Warm-up")
        case .mobility:  String(localized: "Mobility")
        case .stretch:   String(localized: "Stretch")
        case .rehab:     String(localized: "Rehab")
        }
    }

    /// The SF Symbol the card headers and picker rows show for this kind.
    var symbolName: String {
        switch self {
        case .mainLift:  "figure.strengthtraining.traditional"
        case .variation: "dumbbell.fill"
        case .accessory: "figure.strengthtraining.functional"
        case .warmUp:    "flame.fill"
        case .mobility:  "figure.cooldown"
        case .stretch:   "figure.flexibility"
        case .rehab:     "cross.case.fill"
        }
    }

    /// The fixed tint paired with `symbolName` — lift kinds share a purple→blue family,
    /// movement kinds get separated hues.
    var tint: Color {
        switch self {
        case .mainLift:  CapyTheme.accent
        case .variation: .indigo
        case .accessory: .blue
        case .warmUp:    .orange
        case .mobility:  .teal
        case .stretch:   .green
        case .rehab:     CapyTheme.accentAlt
        }
    }
}
