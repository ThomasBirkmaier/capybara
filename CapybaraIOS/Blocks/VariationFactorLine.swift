import SwiftUI
import SwiftData
import CapybaraTraining

/// A variation's factor next to what its own sets say (issue #735): one quiet line
/// "Factor 0.8 · your sets say 0.93 (8 days)", and, once the sets clearly disagree, the offer to
/// use the learned factor as the shared `CapyHintBand`. Nothing changes without the athlete's tap
/// and a confirmation; "Not now" keeps quiet until the learned factor has moved on
/// (`VariationFactorDeclines`).
struct VariationFactorLine: View {
    let variation: Exercise
    let factor: FactorEstimate.VariationFactor
    /// The base lift's name, for the offer's wording.
    let baseName: String
    /// Called after "Not now", so a host that lists only due offers can drop this one.
    var onDeclined: () -> Void = {}

    @Environment(\.modelContext) private var modelContext
    @State private var pendingAdoption: FactorEstimate.Proposal?
    /// Bumped by "Not now", so the body reads the stored decline again.
    @State private var declines = 0

    private static func text(_ value: Double) -> String { IOSFormat.weight(value) }

    static func summary(_ factor: FactorEstimate.VariationFactor) -> String {
        let entered = text(factor.entered)
        let learned = text(FactorEstimate.rounded(factor.learned.factor))
        let days = factor.learned.measuredDays
        return days == 1
            ? String(localized: "Factor \(entered) · your sets say \(learned) (1 day)")
            : String(localized: "Factor \(entered) · your sets say \(learned) (\(days) days)")
    }

    /// The due proposal, unless the athlete declined it and it hasn't moved on since.
    private var offer: FactorEstimate.Proposal? {
        _ = declines
        return VariationFactorDeclines.offer(for: factor)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            Label {
                Text(Self.summary(factor))
            } icon: {
                Image(systemName: "multiply.circle")
            }
            .font(.capyCaption)
            .foregroundStyle(CapyTheme.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if let offer {
                let proposed = Self.text(offer.proposed)
                let entered = Self.text(offer.entered)
                CapyHintBand(
                    title: String(localized: "\(factor.name): use factor \(proposed) instead of \(entered)?"),
                    message: String(localized: "Your sets put \(factor.name) at \(proposed) × \(baseName)."),
                    acceptTitle: String(localized: "Use \(proposed)"),
                    declineTitle: String(localized: "Not now"),
                    onAccept: { pendingAdoption = offer },
                    onDecline: {
                        VariationFactorDeclines.decline(offer, for: factor.id)
                        declines += 1
                        onDeclined()
                    }
                )
                // Issue #1098: asked at the band whose "Use" asked it.
                .confirmationDialog(
                    "Use the learned factor?",
                    isPresented: Binding(
                        get: { pendingAdoption != nil },
                        set: { if !$0 { pendingAdoption = nil } }
                    ),
                    titleVisibility: .visible,
                    presenting: pendingAdoption
                ) { proposal in
                    Button("Use \(Self.text(proposal.proposed))") { adopt(proposal) }
                } message: { proposal in
                    Text(Self.adoptionMessage(name: factor.name, factor: Self.text(proposal.proposed), base: baseName))
                }
            }
        }
    }

    /// What the confirmation says, in one sentence: the factor applies at once, the running block
    /// included (its frozen 1RMs hold only the main lifts).
    private static func adoptionMessage(name: String, factor: String, base: String) -> String {
        String(localized: "\(name)'s 1RM becomes \(factor) × \(base) right away, in the running block too.")
    }

    /// Sets the variation's factor, as the exercise editor does; nothing when the factor changed
    /// since the offer was made (an edit or an imported plan in between), so it is never overwritten.
    private func adopt(_ proposal: FactorEstimate.Proposal) {
        pendingAdoption = nil
        guard !variation.isDeleted, variation.kind == .variation,
              let current = variation.oneRMFactor, abs(current - proposal.entered) < 1e-6 else { return }
        variation.oneRMFactor = proposal.proposed
        modelContext.saveChanges()
        VariationFactorDeclines.clear(factor.id)
    }
}

/// The factor proposals the athlete answered "Not now" to (issue #735): per variation the
/// declined value and the factor it was offered against, so the same proposal doesn't come back
/// on every visit (`FactorEstimate.isNews`). A convenience on this device, not training data: kept
/// in `UserDefaults`, outside the store and the backup, like `OneRepMaxEstimateDeclines`.
enum VariationFactorDeclines {
    private static func key(_ exerciseID: UUID) -> String {
        "variationFactor.declined.\(exerciseID.uuidString)"
    }
    private static func enteredKey(_ exerciseID: UUID) -> String {
        "variationFactor.declinedEntered.\(exerciseID.uuidString)"
    }

    /// The offer to show for `factor`: its proposal unless declined and not moved on since
    /// (`FactorEstimate.offer`).
    static func offer(
        for factor: FactorEstimate.VariationFactor, defaults: UserDefaults = .standard
    ) -> FactorEstimate.Proposal? {
        let declined = defaults.double(forKey: key(factor.id))
        let entered = defaults.double(forKey: enteredKey(factor.id))
        return FactorEstimate.offer(
            factor.proposal, entered: factor.entered,
            declined: declined > 0 ? declined : nil, declinedEntered: entered > 0 ? entered : nil
        )
    }

    static func decline(
        _ proposal: FactorEstimate.Proposal, for exerciseID: UUID, defaults: UserDefaults = .standard
    ) {
        defaults.set(proposal.proposed, forKey: key(exerciseID))
        defaults.set(proposal.entered, forKey: enteredKey(exerciseID))
    }

    static func clear(_ exerciseID: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(exerciseID))
        defaults.removeObject(forKey: enteredKey(exerciseID))
    }
}
