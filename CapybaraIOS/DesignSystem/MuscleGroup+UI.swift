import SwiftUI
import CapybaraTraining

/// iOS presentation of the Core `MuscleGroup`: localized name, SF symbol and the fixed tint
/// the tonnage sheet's group cards and sankey ribbons use. Presentation only — Core stays
/// UI-free.
extension MuscleGroup {

    var displayName: String {
        switch self {
        case .chest:             String(localized: "Chest")
        case .shoulders:         String(localized: "Shoulders")
        case .triceps:           String(localized: "Triceps")
        case .biceps:            String(localized: "Biceps")
        case .forearms:          String(localized: "Forearms")
        case .latsUpperBack:     String(localized: "Back (Lats)")
        case .lowerBackErectors: String(localized: "Lower Back")
        case .trapsNeck:         String(localized: "Traps")
        case .core:              String(localized: "Core")
        case .quads:             String(localized: "Quads")
        case .hamstrings:        String(localized: "Hamstrings")
        case .glutes:            String(localized: "Glutes")
        case .calves:            String(localized: "Calves")
        }
    }

    var symbolName: String {
        switch self {
        case .chest:             "figure.strengthtraining.traditional"
        case .shoulders:         "figure.arms.open"
        case .triceps:           "figure.boxing"
        case .biceps:            "dumbbell.fill"
        case .forearms:          "figure.climbing"
        case .latsUpperBack:     "figure.rower"
        case .lowerBackErectors: "figure.stand"
        case .trapsNeck:         "person.bust.fill"
        case .core:              "figure.core.training"
        case .quads:             "figure.step.training"
        case .hamstrings:        "figure.run"
        case .glutes:            "figure.stairs"
        case .calves:            "figure.jumprope"
        }
    }

    var tint: Color {
        switch self {
        case .chest:             CapyTheme.accentAlt
        case .shoulders:         .orange
        case .triceps:           .yellow
        case .biceps:            .red
        case .forearms:          .brown
        case .latsUpperBack:     .blue
        case .lowerBackErectors: .indigo
        case .trapsNeck:         .cyan
        case .core:              .mint
        case .quads:             CapyTheme.accent
        case .hamstrings:        .teal
        case .glutes:            .green
        case .calves:            .gray
        }
    }
}
