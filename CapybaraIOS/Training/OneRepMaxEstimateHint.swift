import SwiftUI
import CapybaraTraining

/// The offer before a training to plan a main lift with its running estimate (issue #664):
/// "Bench Press: plan with 104 kg instead of 111.5 kg?" with what the estimate rests on. Shown
/// only until the session starts, as the shared `CapyHintBand`. Nothing changes without the
/// athlete's tap; "Not now" keeps quiet until the estimate has moved on (`OneRepMaxEstimateDeclines`).
struct OneRepMaxEstimateHint: View {
    let offer: OneRepMaxEstimate.LiftEstimate
    let proposal: OneRepMaxEstimate.Proposal
    let unit: UnitSystem
    let onAccept: () -> Void
    let onDecline: () -> Void

    private func weight(_ kilograms: Double) -> String {
        "\(IOSFormat.weight(kilograms, unit: unit)) \(unit.unitLabel)"
    }

    private var question: String {
        let proposed = weight(proposal.proposed)
        let working = weight(proposal.working)
        return String(localized: "\(offer.name): plan with \(proposed) instead of \(working)?")
    }

    private var reason: String {
        let value = proposal.estimate.valueText(unit: unit)
        let support = proposal.estimate.supportText
        let basis = String(localized: "Your recent sets put your 1RM at \(value) (\(support)).")
        let effect = proposal.isLower
            ? String(localized: "The weights of this block get lighter.")
            : String(localized: "The weights of this block get heavier.")
        return basis + " " + effect
    }

    var body: some View {
        CapyHintBand(
            title: question,
            message: reason,
            acceptTitle: String(localized: "Use estimate"),
            declineTitle: String(localized: "Not now"),
            onAccept: onAccept,
            onDecline: onDecline
        )
    }
}

/// The offers before a training as one quiet line (issue #707): "New 1RM estimate: Squat and
/// Bench Press", which a tap opens into the hint bands. Closed it takes one row, so the card of
/// the first exercise stays on screen before the start.
struct OneRepMaxEstimateOffers: View {
    let offers: [OneRepMaxEstimate.LiftEstimate]
    let unit: UnitSystem
    let onAccept: (OneRepMaxEstimate.LiftEstimate) -> Void
    let onDecline: (OneRepMaxEstimate.LiftEstimate) -> Void

    @State private var isExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var summary: String {
        let lifts = offers.map(\.name).formatted(.list(type: .and))
        return String(localized: "New 1RM estimate: \(lifts)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space12) {
            Button {
                withAnimation(reduceMotion ? nil : CapyTheme.Motion.move) { isExpanded.toggle() }
            } label: {
                HStack(spacing: CapyTheme.space8) {
                    Text(summary)
                        .font(.capyLabel.weight(.semibold))
                        .foregroundStyle(CapyTheme.cautionText)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .padding(.horizontal, CapyTheme.cardPadding)
                .padding(.vertical, CapyTheme.space8)
                .frame(minHeight: CapyTheme.minTarget)
                .background(
                    RoundedRectangle(cornerRadius: CapyTheme.radiusControl, style: .continuous)
                        .fill(CapyTheme.caution.opacity(0.10))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
            if isExpanded {
                ForEach(offers) { offer in
                    if let proposal = offer.proposal {
                        OneRepMaxEstimateHint(
                            offer: offer, proposal: proposal, unit: unit,
                            onAccept: { onAccept(offer) },
                            onDecline: { onDecline(offer) }
                        )
                    }
                }
            }
        }
    }
}

/// The proposals the athlete answered "Not now" to (issue #664): per exercise the declined value
/// and the working 1RM it was offered against, both in kg, so the same proposal doesn't come
/// back before every training (`OneRepMaxEstimate.isNews`). A convenience on this device, not
/// training data: kept in `UserDefaults`, outside the store and the backup.
enum OneRepMaxEstimateDeclines {
    private static func key(_ exerciseID: UUID) -> String {
        "oneRepMaxEstimate.declined.\(exerciseID.uuidString)"
    }
    private static func workingKey(_ exerciseID: UUID) -> String {
        "oneRepMaxEstimate.declinedWorking.\(exerciseID.uuidString)"
    }

    /// The declined value for the lift, as long as its working 1RM is still `working`: once that
    /// changed, the question is a new one.
    static func declined(_ exerciseID: UUID, working: Double, defaults: UserDefaults = .standard) -> Double? {
        let value = defaults.double(forKey: key(exerciseID))
        guard value > 0, abs(defaults.double(forKey: workingKey(exerciseID)) - working) < 0.001 else { return nil }
        return value
    }

    static func decline(
        _ proposal: OneRepMaxEstimate.Proposal, for exerciseID: UUID, defaults: UserDefaults = .standard
    ) {
        defaults.set(proposal.proposed, forKey: key(exerciseID))
        defaults.set(proposal.working, forKey: workingKey(exerciseID))
    }

    static func clear(_ exerciseID: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(exerciseID))
        defaults.removeObject(forKey: workingKey(exerciseID))
    }
}

// MARK: - Wording

extension OneRepMaxEstimate.Current {
    /// "104.4 kg ± 3 kg": the estimate to one decimal, its 80 % band to the half unit.
    func valueText(unit: UnitSystem) -> String {
        let value = (unit.fromKg(kilograms) * 10).rounded() / 10
        let spread = (unit.fromKg(band) * 2).rounded() / 2
        return "\(IOSFormat.weight(value)) \(unit.unitLabel) ± \(IOSFormat.weight(spread)) \(unit.unitLabel)"
    }

    /// "6 sessions in the last 6 weeks": how many measured days carry the estimate.
    var supportText: String {
        supportDays == 1
            ? String(localized: "1 session in the last 6 weeks")
            : String(localized: "\(supportDays) sessions in the last 6 weeks")
    }

    /// "Estimate 104.4 kg ± 3 kg · 6 sessions in the last 6 weeks", the line under a tracked 1RM.
    func summaryText(unit: UnitSystem) -> String {
        String(localized: "Estimate \(valueText(unit: unit)) · \(supportText)")
    }
}

extension OneRMSource {
    /// The caption under a 1RM the athlete didn't type in; nil for an entered value.
    var caption: String? {
        switch self {
        case .entered: nil
        case .projected: String(localized: "Projected")
        case .estimated: String(localized: "From estimate")
        }
    }
}
