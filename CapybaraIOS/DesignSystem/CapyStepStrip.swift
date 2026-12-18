import SwiftUI

/// Shared bar vocabulary of the profile strips (issue #525): the ride profile
/// (`RideProfileStrip`) and the step strips of weeks, sets and blocks draw with the same corner,
/// gap and fills. Done bars carry the data color (issue #956): `strength` for sets, weeks and
/// blocks, `ride` for a ride's segments.
enum CapyStrip {
    static let cornerRadius: CGFloat = 3
    static let spacing: CGFloat = 3
    /// Done steps (sets, weeks, blocks).
    static let doneFill = CapyTheme.strength.opacity(0.55)
    /// Finished ride segments.
    static let rideDoneFill = CapyTheme.ride.opacity(0.55)
    /// Upcoming steps and segments.
    static let openFill = CapyTheme.surfaceRaised
    /// Deload weeks.
    static let deloadFill = CapyTheme.zone(2).opacity(0.55)
    /// The step in progress (it breathes).
    static let currentFill = CapyTheme.ink

    static var barShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }
}

/// One bar of a `CapyStepStrip`.
struct CapyStripStep: Identifiable, Equatable {
    enum Phase: Equatable {
        case done, current, open, deload
    }

    let id: Int
    /// Bar height relative to the strip's tallest step, 0…1 (planned volume, load, sets…).
    var level: Double
    var phase: Phase
}

/// A profile strip of equal-width steps (issue #525) — weeks of a block, sets of an exercise,
/// blocks of a season — in the language of the ride's interval strip: height ∝ amount, done in
/// `strength` at 55 %, the current step `ink` and breathing, open steps raised grey, deload
/// the zone-2 blue. Small (64 × 28) in lists, full width in cards. Bars grow in when the strip
/// appears.
struct CapyStepStrip: View {
    let steps: [CapyStripStep]
    var height: CGFloat = 28
    /// VoiceOver reads this instead of the individual bars, e.g. "6 weeks, week 4 running".
    let accessibilityLabel: Text

    var body: some View {
        HStack(alignment: .bottom, spacing: CapyStrip.spacing) {
            ForEach(steps, id: \.id) { step in
                bar(step)
                    .frame(maxWidth: .infinity)
                    .frame(height: barHeight(step))
            }
        }
        .frame(height: height, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    @ViewBuilder
    private func bar(_ step: CapyStripStep) -> some View {
        switch step.phase {
        case .done: CapyStrip.barShape.fill(CapyStrip.doneFill)
        case .current: CapyStrip.barShape.fill(CapyStrip.currentFill)
        case .open: CapyStrip.barShape.fill(CapyStrip.openFill)
        case .deload: CapyStrip.barShape.fill(CapyStrip.deloadFill)
        }
    }

    /// A floor of 20 % keeps empty or tiny steps visible as a stub.
    private func barHeight(_ step: CapyStripStep) -> CGFloat {
        max(height * 0.2, height * CGFloat(min(max(step.level, 0), 1)))
    }
}
