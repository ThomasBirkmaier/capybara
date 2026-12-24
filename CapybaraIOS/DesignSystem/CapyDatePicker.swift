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
/// Two shapes, driven by `label`: a bare date chip (a day page's date line) or a `label … chip`
/// form row (BlockFormSheet, OneRepMax). The calendar alone (`CapyCalendarPopover`) also opens
/// from a menu, as the live session's "Change date" does (issue #1095). Optional
/// `lowerBound`/`upperBound` grey out out-of-range days, exactly like the underlying `DatePicker(in:)` overloads.
struct CapyDatePicker: View {
    /// Chip text: `.chip` the full abbreviated date (form rows); `.day` the weekday and no year
    /// for this year ("Mon 28 Dec"), the one place a day's page shows its date (issue #1099). Both
    /// are `accentText` on `tint` while the date can be changed. (The session header's neutral
    /// `.capsule` went with that header, issue #1095.)
    enum Style {
        case chip
        case day
    }

    private let label: LocalizedStringKey?
    @Binding private var selection: Date
    private let lowerBound: Date?
    private let upperBound: Date?
    private let isDisabled: Bool
    private let style: Style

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
            content
                .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
        // A fixed date reads like any other value and just doesn't open (issue #707); `disabled`
        // would grey it out until it looks broken.
        .allowsHitTesting(!isDisabled)
        .accessibilityRemoveTraits(isDisabled ? .isButton : [])
        .popover(isPresented: $isPresented) {
            CapyCalendarPopover(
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
            Text(verbatim: dateText)
        }
        .font(.capyLabel.weight(.medium))
        .foregroundStyle(pillForeground)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(pillBackground)
    }

    private var dateText: String {
        switch style {
        case .chip: selection.formatted(date: .abbreviated, time: .omitted)
        case .day: DayPageHeader<EmptyView>.dateLine(selection)
        }
    }

    /// The chip's accent text says "tap me"; a fixed date is plain text.
    private var pillForeground: Color {
        isDisabled ? CapyTheme.ink : CapyTheme.accentText
    }

    private var pillBackground: some View {
        RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
            .fill(isDisabled ? CapyTheme.surfaceRaised : CapyTheme.tint)
    }
}

/// The graphical calendar inside the popover. `armed` flips true after the first frame so a
/// possible appear-time write to `selection` doesn't count as a user pick and auto-dismiss. Also
/// opened on its own from a menu (the live session's "Change date", issue #1095).
struct CapyCalendarPopover: View {
    @Binding var selection: Date
    let lowerBound: Date?
    let upperBound: Date?
    let onPick: () -> Void

    @State private var armed = false

    var body: some View {
        picker
            .datePickerStyle(.graphical)
            .labelsHidden()
            // Not the accent: the chosen day's number is white on it, which Graphite dark's white
            // accent would swallow.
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
