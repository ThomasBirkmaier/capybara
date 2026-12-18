import SwiftUI

/// A themed date field that behaves like the native compact `DatePicker`, but closes the
/// calendar the instant a day is tapped — no separate "tap outside to dismiss" step.
///
/// The native `.compact` picker owns its calendar popover internally and gives no hook into it,
/// so this control presents its own `.popover` with a `.graphical` picker and dismisses it from
/// `onChange`. `armed` guards against an appear-time normalization write firing `onChange` before
/// the user has actually picked (which would slam the popover shut immediately) — the graphical
/// picker only counts once the first frame has settled.
///
/// Two shapes, driven by `label`: a bare date pill (header/inline use — SessionHeader, PlanDay)
/// or a `label … pill` form row (BlockFormSheet, OneRepMax). Optional `lowerBound`/`upperBound`
/// grey out out-of-range days, exactly like the underlying `DatePicker(in:)` overloads.
struct CapyDatePicker: View {
    /// Pill appearance: `.chip` is the rounded-rect chip with the full abbreviated date
    /// (form rows, PlanDay, the ride day), `accentText` on `tint` while it can be changed;
    /// `.capsule` is the neutral short-date tag for compact headers (day + abbreviated month,
    /// no year): `muted` on `surface` with a hairline at radius 10, with the 44-pt hit floor.
    enum Style {
        case chip
        case capsule
    }

    private let label: LocalizedStringKey?
    @Binding private var selection: Date
    private let lowerBound: Date?
    private let upperBound: Date?
    private let isDisabled: Bool
    private let style: Style

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isPresented = false

    init(
        _ label: LocalizedStringKey? = nil,
        selection: Binding<Date>,
        lowerBound: Date? = nil,
        upperBound: Date? = nil,
        isDisabled: Bool = false,
        style: Style = .chip
    ) {
        self.label = label
        self._selection = selection
        self.lowerBound = lowerBound
        self.upperBound = upperBound
        self.isDisabled = isDisabled
        self.style = style
    }

    init(
        _ label: LocalizedStringKey? = nil,
        selection: Binding<Date>,
        in range: ClosedRange<Date>,
        isDisabled: Bool = false
    ) {
        self.init(label, selection: selection, lowerBound: range.lowerBound,
                  upperBound: range.upperBound, isDisabled: isDisabled)
    }

    init(
        _ label: LocalizedStringKey? = nil,
        selection: Binding<Date>,
        in range: PartialRangeThrough<Date>,
        isDisabled: Bool = false
    ) {
        self.init(label, selection: selection, upperBound: range.upperBound, isDisabled: isDisabled)
    }

    init(
        _ label: LocalizedStringKey? = nil,
        selection: Binding<Date>,
        in range: PartialRangeFrom<Date>,
        isDisabled: Bool = false
    ) {
        self.init(label, selection: selection, lowerBound: range.lowerBound, isDisabled: isDisabled)
    }

    var body: some View {
        Button { isPresented = true } label: {
            // The capsule variant stays visually small but keeps the 44-pt tap floor.
            content
                .frame(minHeight: style == .capsule ? CapyTheme.minTarget : 0)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // A fixed date reads like any other value and just doesn't open (issue #707); `disabled`
        // would grey it out until it looks broken.
        .allowsHitTesting(!isDisabled)
        .accessibilityRemoveTraits(isDisabled ? .isButton : [])
        .popover(isPresented: $isPresented) {
            CalendarPopover(
                selection: $selection,
                lowerBound: lowerBound,
                upperBound: upperBound,
                onPick: { isPresented = false }
            )
        }
    }

    @ViewBuilder private var content: some View {
        if let label {
            HStack {
                Text(label)
                    .foregroundStyle(CapyTheme.ink)
                Spacer(minLength: 12)
                pill
            }
            // The Spacer gap is empty; without this only the label/pill would be tappable.
            .contentShape(Rectangle())
        } else {
            pill
        }
    }

    private var pill: some View {
        HStack(spacing: 5) {
            Image(systemName: "calendar")
                .font(.caption2)
            Text(selection, format: dateFormat)
                .lineLimit(style == .capsule ? 1 : nil)
                .minimumScaleFactor(style == .capsule ? 0.7 : 1)
        }
        .font(.capyLabel.weight(.medium))
        .foregroundStyle(pillForeground)
        .padding(.horizontal, style == .capsule ? CapyTheme.space12 : 10)
        .padding(.vertical, 5)
        // The capsule mirrors the session header's Start/Skip cluster footprint
        // (44 + 8 + 44 incl. gap) so the header's left and right blocks match (issue #202).
        // At the accessibility sizes the date needs more than that footprint (#698).
        .frame(
            width: style == .capsule && !dynamicTypeSize.isAccessibilitySize
                ? CapyTheme.minTarget * 2 + CapyTheme.space8 : nil,
            height: style == .capsule && !dynamicTypeSize.isAccessibilitySize ? CapyTheme.minTarget : nil
        )
        .frame(minHeight: style == .capsule ? CapyTheme.minTarget : nil)
        .background(pillBackground)
    }

    private var dateFormat: Date.FormatStyle {
        switch style {
        case .chip: Date.FormatStyle(date: .abbreviated)
        case .capsule: .dateTime.day().month(.abbreviated)
        }
    }

    /// The chip's accent text says "tap me"; a fixed date is plain text. The header's tag stays
    /// neutral, as in the mockup's session header.
    private var pillForeground: Color {
        switch style {
        case .chip: isDisabled ? CapyTheme.ink : CapyTheme.accentText
        case .capsule: CapyTheme.muted
        }
    }

    @ViewBuilder private var pillBackground: some View {
        let shape = RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
        switch style {
        case .chip:
            shape.fill(isDisabled ? CapyTheme.surfaceRaised : CapyTheme.tint)
        case .capsule:
            shape
                .fill(CapyTheme.surface)
                .overlay(shape.strokeBorder(CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth))
        }
    }
}

/// The graphical calendar inside the popover. `armed` flips true after the first frame so a
/// possible appear-time write to `selection` doesn't count as a user pick and auto-dismiss.
private struct CalendarPopover: View {
    @Binding var selection: Date
    let lowerBound: Date?
    let upperBound: Date?
    let onPick: () -> Void

    @State private var armed = false

    var body: some View {
        picker
            .datePickerStyle(.graphical)
            .labelsHidden()
            // The system tint, not the accent: the chosen day's number is white on it, which
            // Graphite dark's white accent would swallow.
            .tint(CapyTheme.controlTint)
            .padding()
            .frame(minWidth: 320)
            .presentationCompactAdaptation(.popover)
            .onChange(of: selection) { _, _ in
                guard armed else { return }
                onPick()
            }
            .task { armed = true }
    }

    // SwiftUI has no single init taking optionally-open-ended bounds on both sides, so the four
    // combinations pick the matching `in:` overload (mirrors the old SessionHeader switch).
    @ViewBuilder private var picker: some View {
        switch (lowerBound, upperBound) {
        case let (low?, high?):
            DatePicker("", selection: $selection, in: low...high, displayedComponents: .date)
        case let (low?, nil):
            DatePicker("", selection: $selection, in: low..., displayedComponents: .date)
        case let (nil, high?):
            DatePicker("", selection: $selection, in: ...high, displayedComponents: .date)
        case (nil, nil):
            DatePicker("", selection: $selection, displayedComponents: .date)
        }
    }
}
