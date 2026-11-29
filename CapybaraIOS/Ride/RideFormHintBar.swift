import SwiftUI
import CapybaraTraining

/// The quiet hint above the ride's buttons when heart rate and power don't match (issue #468):
/// one sentence, "Apply" and "No". No alert, no sound; `RideSessionView` shows it at most once per
/// segment.
struct RideFormHintBar: View {
    let direction: RideFormAdvisor.Direction
    let onApply: () -> Void
    let onDecline: () -> Void

    var body: some View {
        HStack(spacing: CapyTheme.space12) {
            Image(systemName: direction == .lower ? "heart.fill" : "heart")
                .foregroundStyle(TargetCorridor.Metric.heartRate.tint)
                .accessibilityHidden(true)
            Text(verbatim: Self.text(direction))
                .font(.capyLabel)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("No", action: onDecline)
                .buttonStyle(.bordered)
                .tint(.secondary)
            Button("Apply", action: onApply)
                .buttonStyle(.borderedProminent)
                .tint(CapyTheme.accent)
        }
        .padding(CapyTheme.space12)
        .background(
            RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
                .fill(CapyTheme.surfaceRaised)
        )
        .accessibilityElement(children: .contain)
    }

    static func text(_ direction: RideFormAdvisor.Direction) -> String {
        let percent = PercentFormat.signed(direction.percent)
        switch direction {
        case .lower: return String(localized: "Heart rate high for this power. Form \(percent)?")
        case .raise: return String(localized: "Heart rate low for this power. Form \(percent)?")
        }
    }
}

enum RideFormText {
    /// "Form −5 % during the ride, from 24:10"
    static func change(_ change: RideFormChange) -> String {
        let percent = PercentFormat.signed(change.percent)
        return String(localized: "Form \(percent) during the ride, from \(RideFormat.clock(change.second))")
    }
}
