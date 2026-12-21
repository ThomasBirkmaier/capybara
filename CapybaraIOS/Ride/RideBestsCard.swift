import SwiftUI
import CapybaraTraining

/// New bests after a ride (issue #469): one row per profile value the ride beat ("New MAP:
/// 312 W instead of 300 W") with "Apply". Applying changes the power profile (Progress › Bike);
/// nothing changes without a tap. Shown by `RiddenRidePage` only when the ride beat an entered value.
struct RideBestsCard: View {
    let suggestions: [RideBests.Suggestion]
    let onApply: (RideBests.Suggestion) -> Void

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                Text("New bests")
                    .font(.capyCardTitle)
                    .foregroundStyle(CapyTheme.ink)
                ForEach(suggestions, id: \.value) { suggestion in
                    HStack(spacing: CapyTheme.space12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: RideBestsText.headline(suggestion))
                                .font(.capyLabel)
                                .foregroundStyle(CapyTheme.ink)
                            Text(verbatim: RideBestsText.detail(suggestion))
                                .font(.capyCaption)
                                .foregroundStyle(CapyTheme.muted)
                        }
                        Spacer(minLength: 0)
                        Button("Apply") { onApply(suggestion) }
                            .buttonStyle(RideBarButtonStyle(prominent: true))
                    }
                    .accessibilityElement(children: .combine)
                }
                Text("Applying updates your power profile in Progress › Bike.")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
    }
}

enum RideBestsText {
    /// "New MAP: 312 W instead of 300 W"
    static func headline(_ suggestion: RideBests.Suggestion) -> String {
        let suggested = value(suggestion.suggested, of: suggestion.value)
        let current = value(suggestion.current, of: suggestion.value)
        return String(localized: "New \(name(suggestion.value)): \(suggested) instead of \(current)")
    }

    /// Where the value comes from.
    static func detail(_ suggestion: RideBests.Suggestion) -> String {
        switch suggestion.value {
        case .power(.sprint): return String(localized: "Best 5 s of this ride")
        case .power(.anaerobic): return String(localized: "Best minute of this ride")
        case .power(.map): return String(localized: "Best 5 min of this ride")
        case .power(.threshold): return String(localized: "95 % of the best 20 min of this ride")
        case .maxHeartRate: return String(localized: "Highest heart rate held for 5 s")
        }
    }

    static func name(_ value: RideBests.Value) -> String {
        switch value {
        case .power(let reference): return reference.shortTitle
        case .maxHeartRate: return String(localized: "max HR")
        }
    }

    /// The number and its unit, joined by a no-break space so the unit never wraps alone.
    static func value(_ number: Int, of value: RideBests.Value) -> String {
        switch value {
        case .power: return "\(number)\u{00A0}W"
        case .maxHeartRate: return "\(number)\u{00A0}bpm"
        }
    }
}
