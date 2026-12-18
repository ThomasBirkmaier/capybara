import SwiftUI
import CapybaraTraining

/// One quiet line under a lift's 1RM figures (issue #734): whether its weights and estimates read
/// the general chart or the athlete's own curve, and what the own curve says.
struct LoadCurveLine: View {
    /// What was learned for the lift (`LoadCurves.learned(for:)`); nil without measured sets.
    let learned: LoadCurve.Learned?

    var body: some View {
        Label {
            Text(Self.text(learned))
        } icon: {
            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
        }
        .font(.capyCaption)
        .foregroundStyle(CapyTheme.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    static func text(_ learned: LoadCurve.Learned?) -> String {
        guard let learned else { return String(localized: "Load curve: general") }
        switch learned.reading {
        case .general(let days):
            let needed = LoadCurve.minimumPersonalDays
            return String(localized: "Load curve: general · \(days) of \(needed) training days measured")
        case .matchesChart:
            return String(localized: "Load curve: personal · matches the general chart")
        case .harder(let percent):
            return String(
                localized: "Load curve: personal · long sets are \(percent) % harder for you than the chart says"
            )
        case .easier(let percent):
            return String(
                localized: "Load curve: personal · long sets are \(percent) % easier for you than the chart says"
            )
        }
    }
}
