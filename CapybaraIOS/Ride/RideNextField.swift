import SwiftUI
import CapybaraTraining

/// The field at the foot of a planned ride (issue #1144): what comes next with its targets on the
/// left, the − / + for the efforts on the right. Always in the same place, also with the ride's
/// controls put away (#1054), so a tired hand finds it.
struct RideNextField: View {
    /// The next segment; nil in the last one.
    let next: RideSegment?
    /// nil where there is no effort to move (`RideEfforts.control`), and before the start.
    let control: RideEfforts.Control?
    var profile: PowerProfile?
    /// true = harder.
    let onStep: (Bool) -> Void

    var body: some View {
        CapyAdaptiveStack(stackedSpacing: CapyTheme.space8) {
            nextColumn
                .frame(maxWidth: .infinity, alignment: .leading)
            if let control {
                RideEffortControl(control: control, onStep: onStep)
            }
        }
        .padding(.horizontal, CapyTheme.cardPadding)
        .padding(.vertical, CapyTheme.space8)
        .capyCardBackground(CapyTheme.surface)
        .environment(\.capyInsideCard, true)
    }

    @ViewBuilder
    private var nextColumn: some View {
        if let next {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: CapyTheme.space4) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(RideProgressBar.color(of: next, profile: profile))
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text("Next · \(RideFormat.clock(next.seconds))")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
                target(next)
                if let cadence = next.cadence {
                    Text(verbatim: RideFormat.range(cadence, unit: TargetCorridor.Metric.cadence.unit, none: ""))
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityElement(children: .combine)
        } else {
            Text("Last interval")
                .font(.capyLabel)
                .foregroundStyle(CapyTheme.muted)
        }
    }

    /// The one number the segment is about: the heart rate it holds, the watts, or "Free".
    @ViewBuilder
    private func target(_ next: RideSegment) -> some View {
        if next.holdsHeartRate {
            Text(RideHoldText.heartTinted("♥ \(RideHoldText.bpmBand(next))", color: CapyTheme.ink))
                .font(.capyNum)
        } else if next.mode == .erg, let watts = next.ergTarget {
            ValueUnitText("\(watts)", unit: TargetCorridor.Metric.power.unit, size: .prominent)
        } else if let power = next.power {
            ValueUnitText(
                RideFormat.range(power, unit: "", none: ""), unit: TargetCorridor.Metric.power.unit, size: .prominent
            )
        } else {
            Text("Free")
                .font(.capyNumL)
                .foregroundStyle(CapyTheme.ink)
        }
    }
}

/// − "Efforts −10 %, 260 → 235" +. VoiceOver reads it as one adjustable element.
private struct RideEffortControl: View {
    let control: RideEfforts.Control
    let onStep: (Bool) -> Void

    private static let buttonSize: CGFloat = 52

    var body: some View {
        HStack(spacing: CapyTheme.space8) {
            step("minus", raise: false)
            VStack(spacing: 0) {
                Text("Efforts")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                Text(verbatim: percentText)
                    .font(.capyNum)
                    .foregroundStyle(CapyTheme.ink)
                    .capyNumericText(value: Double(control.percent))
                Text(verbatim: wattsText)
                    .font(.capyCaption.monospacedDigit())
                    .foregroundStyle(CapyTheme.muted)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            // Wide enough for "260 → 235", so the buttons don't move when the text changes.
            .frame(minWidth: 72)
            step("plus", raise: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Efforts"))
        .accessibilityValue(Text("\(percentText), \(control.targetWatts) W"))
        .accessibilityHint(Text("Moves this and every coming effort by 5 %"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: tap(raise: true)
            case .decrement: tap(raise: false)
            @unknown default: break
            }
        }
        .capyHaptic(.formStep, trigger: control.percent)
    }

    private var percentText: String {
        control.percent == 0 ? String(localized: "Plan") : PercentFormat.signed(control.percent)
    }

    private var wattsText: String {
        control.targetWatts == control.plannedWatts
            ? "\(control.plannedWatts) W" : "\(control.plannedWatts) → \(control.targetWatts)"
    }

    private func tap(raise: Bool) {
        guard control.percent(raised: raise) != nil else { return }
        onStep(raise)
    }

    private func step(_ symbol: String, raise: Bool) -> some View {
        let isEnabled = control.percent(raised: raise) != nil
        return Button {
            tap(raise: raise)
        } label: {
            Image(systemName: symbol)
                // A symbol sized to its fixed frame, not to the text around it.
                // swiftlint:disable:next fixed_font_size
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(isEnabled ? CapyTheme.ink : CapyTheme.faint)
                .frame(width: Self.buttonSize, height: Self.buttonSize)
                .background(Circle().fill(CapyTheme.surfaceRaised))
                .contentShape(Circle())
        }
        .buttonStyle(.capyPress)
        .disabled(!isEnabled)
    }
}

/// Lets the ride's cards fill the screen (issue #1144): with room to spare the graphs grow, and
/// with too little the page scrolls as before (#484).
struct RideFillingCards: ViewModifier {
    /// The scroll view's height between its bars, 0 until it is laid out.
    @State private var room: CGFloat = 0

    func body(content: Content) -> some View {
        ScrollView {
            content
                .frame(minHeight: room, alignment: .top)
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            let insets = geometry.contentInsets
            return max(0, (geometry.containerSize.height - insets.top - insets.bottom).rounded(.down))
        } action: { _, height in
            room = height
        }
    }
}
