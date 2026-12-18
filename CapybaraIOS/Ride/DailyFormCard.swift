import SwiftUI
import CapybaraTraining

/// The day's form before a ride (issue #462, mockup "3 · Library session +
/// daily form"): "All values" with ± in 1 % steps on top; with a power profile, the four values
/// below, each with its own ± and the resulting watts. Every change is written straight through
/// `scaling`, so the ride's targets update at once. Applies to this ride only.
///
/// `profile == nil` shows only "All values" — for rides written in absolute watts, whose
/// reference values are unknown.
struct DailyFormCard: View {
    @Binding var scaling: DailyScaling
    let profile: PowerProfile?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        header
                        Spacer(minLength: CapyTheme.space8)
                        headerNote
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        header
                        headerNote
                    }
                }
                row(
                    title: String(localized: "All values"),
                    percent: scaling.overallPercent,
                    result: nil
                ) { scaling.setOverall(scaling.overallPercent + $0) }

                if let profile {
                    ForEach(PowerProfile.Reference.allCases.reversed(), id: \.self) { reference in
                        if let watts = profile.scaledWatts(for: reference, scaling: scaling) {
                            RideTableSeparator()
                            row(
                                title: reference.shortTitle,
                                percent: scaling.percent(for: reference),
                                result: "\(PowerProfile.roundedToFive(watts)) W"
                            ) { scaling.setPercent(scaling.percent(for: reference) + $0, for: reference) }
                        }
                    }
                }
            }
        }
    }

    private var header: some View {
        Text("Form today")
            .font(.capyCardTitle)
            .foregroundStyle(CapyTheme.ink)
    }

    private var headerNote: some View {
        Text("Applies to this ride only")
            .font(.capyCaption)
            .foregroundStyle(CapyTheme.muted)
    }

    private func row(title: String, percent: Int, result: String?, step: @escaping (Int) -> Void) -> some View {
        // At the accessibility sizes the stepper goes under the title (#698).
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CapyTheme.space8))
            : AnyLayout(HStackLayout(spacing: CapyTheme.space12))
        return layout {
            HStack(spacing: CapyTheme.space12) {
                Text(title)
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let result {
                    Text(verbatim: result)
                        .font(.capyRowValue)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
            RideStepper(
                value: PercentFormat.signed(percent),
                canDecrease: percent > DailyScaling.percentRange.lowerBound,
                canIncrease: percent < DailyScaling.percentRange.upperBound,
                accessibilityName: title,
                onStep: step
            )
        }
    }
}

/// A compact "− value +" stepper for ride settings (issue #462; reused by the free ride, #464).
struct RideStepper: View {
    let value: String
    var canDecrease = true
    var canIncrease = true
    /// Names the value for VoiceOver ("Increase All values").
    let accessibilityName: String
    let onStep: (Int) -> Void
    /// Counts the athlete's own steps, so a value changed from elsewhere isn't felt as one.
    @State private var steps = 0

    var body: some View {
        HStack(spacing: CapyTheme.space4) {
            button("minus", direction: -1, enabled: canDecrease)
            Text(verbatim: value)
                .font(.capyNum)
                .foregroundStyle(CapyTheme.ink)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 56)
                .capyNumericText()
            button("plus", direction: 1, enabled: canIncrease)
        }
        // Issue #958: each step is felt, as on every other form's ±.
        .capyHaptic(.formStep, trigger: steps)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityName))
        .accessibilityValue(Text(verbatim: value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: if canIncrease { step(1) }
            case .decrement: if canDecrease { step(-1) }
            @unknown default: break
            }
        }
    }

    private func step(_ direction: Int) {
        steps += 1
        onStep(direction)
    }

    private func button(_ symbol: String, direction: Int, enabled: Bool) -> some View {
        Button {
            step(direction)
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(CapyTheme.ink)
                .frame(width: 36, height: 36)
                .background(Circle().fill(CapyTheme.surfaceRaised))
                .frame(width: CapyTheme.minTarget, height: CapyTheme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}
