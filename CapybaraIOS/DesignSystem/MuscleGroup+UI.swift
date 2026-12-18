import SwiftUI
import CapybaraTraining

/// iOS presentation of the Core `MuscleGroup`: localized name, SF symbol and the color its
/// shares are drawn in. Presentation only — Core stays UI-free.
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

    /// A group's share is strength data, so every group draws in `strength` (design language:
    /// color on data only for strength and ride). Where neighbours must stay apart, the view
    /// varies the opacity (the sankey's ribbons), never the hue; the name tells the groups apart.
    var tint: Color {
        CapyTheme.strength
    }
}
