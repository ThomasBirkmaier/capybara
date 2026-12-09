import SwiftUI
import CapybaraTraining

/// Overlay shown the moment a completed set implies a new personal record on a main lift.
/// Replaces the plain "Adopt new 1RM?" alert: a calm standard card and a single success haptic
/// frame the decision — "Adopt" records the new dated value, "Not now" dismisses. The value in
/// `capyNumXL` is the loud thing; color stays budgeted to the gain capsule (`success`) and the
/// Adopt button (the screen's one gradient) — the earlier confetti/gold dressing is gone (#212).
/// The block-freeze caveat stays as a footnote so nothing is lost from the old copy.
///
/// Issue #356: `newValue` is an `OneRepMax.estimated` projection from one logged set, not a
/// directly observed max — the headline and copy name it as an estimate ("Estimated new max"),
/// and a provenance line beneath the value names the set it was derived from ("from 80 kg × 6 @
/// RPE 6.5"). The word on THIS card is "Estimated" (the issue's own proposed headline); the value
/// adopting writes still carries `OneRepMaxSettingsScreen`'s "Projected" caption in the 1RM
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
        .sensoryFeedback(.success, trigger: appeared)
    }

    private var card: some View {
        VStack(spacing: CapyTheme.space16) {
            VStack(spacing: CapyTheme.space4) {
                Text("Estimated new max")
                    .font(.capySectionTitle)
                    .multilineTextAlignment(.center)
                Text(exerciseName)
                    .font(.capyCardHeading)
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: IOSFormat.weight(newValue, unit: prefs.unit))
                    .font(.capyNumXL.weight(.heavy))
                Text(verbatim: prefs.unit.unitLabel)
                    .font(.system(.title3, design: .rounded, weight: .heavy))
                    .foregroundStyle(.secondary)
            }

            // swiftlint:disable:next line_length
            Text("from \(IOSFormat.weight(sourceWeight, unit: prefs.unit)) \(prefs.unit.unitLabel) × \(sourceReps) @ RPE \(IOSFormat.rpe(sourceRPE))")
                .font(.footnote)
                .foregroundStyle(.secondary)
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
                .padding(.vertical, 6)
                .background(CapyTheme.success.opacity(0.15), in: Capsule())
            }

            Text("Previous best \(IOSFormat.weight(previousValue, unit: prefs.unit)) \(prefs.unit.unitLabel)")
                .font(.footnote)
                .foregroundStyle(.secondary)

            VStack(spacing: 10) {
                Button(action: onAdopt) {
                    Text("Adopt new max")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(CapyTheme.gradient, in: Capsule())
                }
                .buttonStyle(.plain)

                Button("Not now", action: onDismiss)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, CapyTheme.space4)

            Text("This block keeps its plan; new blocks use the new value.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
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
