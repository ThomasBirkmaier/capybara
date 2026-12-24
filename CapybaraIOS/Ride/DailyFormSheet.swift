import SwiftUI
import CapybaraTraining

/// The day's form beside a ride's Start (issue #999, in place of the card of #462): "Form" over
/// the percentage of all values. It turns to the accent colour once any value differs from 0 %,
/// and a dot marks a changed single value, so a changed FTP shows while "All values" reads ±0 %.
struct DailyFormButton: View {
    let scaling: DailyScaling
    let action: () -> Void

    var body: some View {
        let state = DailyFormButtonState(scaling)
        let shape = RoundedRectangle(cornerRadius: CapyTheme.radiusControlFiligree, style: .continuous)
        Button(action: action) {
            VStack(spacing: 0) {
                Text("Form")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                HStack(spacing: CapyTheme.space4) {
                    Text(verbatim: PercentFormat.signed(state.overallPercent))
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                    if state.hasSingleChange {
                        Circle()
                            .frame(width: 6, height: 6)
                    }
                }
                .foregroundStyle(state.isChanged ? CapyTheme.accentText : CapyTheme.ink)
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, CapyTheme.space12)
            .frame(minHeight: CapyTheme.primaryButtonHeight)
            .background(CapyTheme.surfaceRaised, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.capyPress)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Form today"))
        .accessibilityValue(Text(verbatim: accessibilityValue(state)))
        .accessibilityAddTraits(.isButton)
    }

    private func accessibilityValue(_ state: DailyFormButtonState) -> String {
        let all = PercentFormat.signed(state.overallPercent)
        return state.hasSingleChange ? String(localized: "\(all), single values changed") : all
    }
}

/// The day's form (#462) in a sheet from `DailyFormButton` (issue #999). It opens at half height,
/// so the ride's chart stays in sight above it and follows each step. "All values" comes first,
/// then the value the ride's hard work is written against (marked), the other values it uses, and
/// the rest (`DailyFormRows`). Every change goes straight through `scaling`. Applies to this ride only.
///
/// `profile == nil` lists only "All values": rides written in absolute watts have no reference
/// values, and without a profile there are none to scale.
struct DailyFormSheet: View {
    @Binding var scaling: DailyScaling
    let profile: PowerProfile?
    /// The library ride, for the order of the values; nil for a ride written in watts.
    let template: RideTemplate?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CapyTheme.space12) {
                    Text("Applies to this ride only")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                    CapyCard {
                        VStack(alignment: .leading, spacing: CapyTheme.space12) {
                            ForEach(Array(rows.enumerated()), id: \.element) { index, row in
                                if index > 0 { RideTableSeparator() }
                                rowView(row)
                            }
                        }
                    }
                }
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.top, CapyTheme.space8)
                .padding(.bottom, CapyTheme.sectionGap)
            }
            .background(CapyTheme.background)
            .navigationTitle("Form today")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") { scaling.reset() }
                        .disabled(scaling.isNeutral)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(CapyTheme.background)
    }

    private var rows: [DailyFormRows.Row] {
        guard let profile else { return [.all] }
        return DailyFormRows.rows(for: template).filter { row in
            guard case .reference(let reference, _) = row else { return true }
            return profile.scaledWatts(for: reference, scaling: scaling) != nil
        }
    }

    @ViewBuilder
    private func rowView(_ row: DailyFormRows.Row) -> some View {
        switch row {
        case .all:
            stepperRow(
                title: String(localized: "All values"), note: nil,
                percent: scaling.overallPercent, result: nil
            ) { scaling.setOverall(scaling.overallPercent + $0) }
        case .reference(let reference, let isMain):
            let watts = profile?.scaledWatts(for: reference, scaling: scaling)
            stepperRow(
                title: reference.shortTitle,
                note: isMain ? String(localized: "Main value of this ride") : nil,
                percent: scaling.percent(for: reference),
                result: watts.map { "\(PowerProfile.roundedToFive($0)) W" }
            ) { scaling.setPercent(scaling.percent(for: reference) + $0, for: reference) }
        }
    }

    private func stepperRow(
        title: String, note: String?, percent: Int, result: String?, step: @escaping (Int) -> Void
    ) -> some View {
        // At the accessibility sizes the stepper goes under the title (#698).
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CapyTheme.space8))
            : AnyLayout(HStackLayout(spacing: CapyTheme.space12))
        return layout {
            HStack(spacing: CapyTheme.space12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.ink)
                    if let note {
                        Text(note)
                            .font(.capyCaption)
                            .foregroundStyle(CapyTheme.accentText)
                    }
                }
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
                .font(.capyRowTitle.weight(.semibold))
                .foregroundStyle(CapyTheme.ink)
                .frame(width: 36, height: 36)
                .background(Circle().fill(CapyTheme.surfaceRaised))
                .frame(width: CapyTheme.minTarget, height: CapyTheme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}
