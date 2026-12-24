import SwiftUI
import CapybaraTraining

/// Overlay shown the moment a completed set implies a new personal record on a main lift.
/// Replaces the plain "Adopt new 1RM?" alert: a calm standard card and a single success haptic
/// frame the decision — "Adopt" records the new dated value, "Not now" dismisses. The value as a
/// large `ValueUnitText` is the loud thing; color stays budgeted to the gain capsule (`success`) and the
/// Adopt button (the screen's one primary) — the earlier confetti/gold dressing is gone (#212).
/// The block-freeze caveat stays as a footnote so nothing is lost from the old copy.
///
/// Issue #356: `newValue` is an `OneRepMax.estimated` projection from one logged set, not a
/// directly observed max — the headline and copy name it as an estimate ("Estimated new max"),
/// and a provenance line beneath the value names the set it was derived from ("from 80 kg × 6 @
/// RPE 6.5"). The word on THIS card is "Estimated" (the issue's own proposed headline); the value
/// adopting writes still carries the "Projected" caption (`OneRepMaxEstimateHint`) in the 1RM
/// history. Same non-observed provenance named at both surfaces, not one shared string — don't
/// "unify" them without first deciding which of the two words wins.
///
/// Presented via `.overlay` above the training cards; it draws its own scrim and ignores the safe
/// area. Honors Reduce Motion (no spring — the screen-level fade only).
struct OneRepMaxCelebrationView: View {
    let exerciseName: String
    let newValue: Double
    let previousValue: Double
    /// The logged set (weight/reps/RPE) the estimate was derived from — issue #356's provenance
    /// line.
    let sourceWeight: Double
    let sourceReps: Int
    let sourceRPE: Double
    let onAdopt: () -> Void
    let onDismiss: () -> Void

    var prefs = WeightUnitPreference()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    private var gain: Double { max(0, newValue - previousValue) }

    var body: some View {
        ZStack {
            CapyTheme.scrim
                .ignoresSafeArea()
                .onTapGesture { onDismiss() }
                .accessibilityHidden(true)

            card
                .padding(.horizontal, CapyTheme.space32)
                .scaleEffect(appeared || reduceMotion ? 1 : 0.96)
                .opacity(appeared || reduceMotion ? 1 : 0)
        }
        // Review L41: VoiceOver stays on the card, hears it arrive and can leave it with the
        // escape gesture, as "Not now".
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, onDismiss)
        .onAppear {
            withAnimation(CapyTheme.Motion.celebrate(reduceMotion: reduceMotion)) {
                appeared = true
            }
            let value = "\(IOSFormat.weight(newValue, unit: prefs.unit)) \(prefs.unit.unitLabel)"
            AccessibilityNotification.Announcement(
                String(localized: "Estimated new max for \(exerciseName): \(value)")
            ).post()
        }
        .capyHaptic(.personalRecord, trigger: appeared)
    }

    private var card: some View {
        VStack(spacing: CapyTheme.space16) {
            VStack(spacing: CapyTheme.space4) {
                Text("Estimated new max")
                    .capySectionTitle()
                    .foregroundStyle(CapyTheme.ink)
                    .multilineTextAlignment(.center)
                Text(exerciseName)
                    .font(.capyCardTitle)
                    .foregroundStyle(CapyTheme.muted)
            }

            ValueUnitText(IOSFormat.weight(newValue, unit: prefs.unit), unit: prefs.unit.unitLabel,
                          size: .large)

            // swiftlint:disable:next line_length
            Text("from \(IOSFormat.weight(sourceWeight, unit: prefs.unit)) \(prefs.unit.unitLabel) × \(sourceReps) @ RPE \(IOSFormat.rpe(sourceRPE))")
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .multilineTextAlignment(.center)

            if gain > 0 {
                Label {
                    Text(verbatim: "+\(IOSFormat.weight(gain, unit: prefs.unit)) \(prefs.unit.unitLabel)")
                } icon: {
                    Image(systemName: "arrow.up.right")
                }
                .font(.capyTag)
                .foregroundStyle(CapyTheme.success)
                .padding(.horizontal, CapyTheme.space12)
                .padding(.vertical, CapyTheme.space8)
                .background(
                    CapyTheme.successTint,
                    in: RoundedRectangle(cornerRadius: CapyTheme.radiusTag, style: .continuous)
                )
            }

            Text("Previous best \(IOSFormat.weight(previousValue, unit: prefs.unit)) \(prefs.unit.unitLabel)")
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)

            VStack(spacing: 10) {
                PrimaryTintButton(title: "Adopt new max", expands: true, action: onAdopt)

                Button("Not now", action: onDismiss)
                    .font(.capyLabel.weight(.medium))
                    .foregroundStyle(CapyTheme.muted)
            }
            .padding(.top, CapyTheme.space4)

            Text("This block keeps its plan; blocks not begun yet use the new value.")
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .multilineTextAlignment(.center)
        }
        .padding(CapyTheme.space24)
        .capyElevatedBackground(.overlay)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            Text(
                // swiftlint:disable:next line_length
                "Estimated new max for \(exerciseName): \(IOSFormat.weight(newValue, unit: prefs.unit)) \(prefs.unit.unitLabel), from \(IOSFormat.weight(sourceWeight, unit: prefs.unit)) \(prefs.unit.unitLabel) × \(sourceReps) at RPE \(IOSFormat.rpe(sourceRPE))"
            )
        )
    }
}
