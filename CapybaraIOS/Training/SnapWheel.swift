import SwiftUI

/// One wheel of the set-logging sheet (live review K-1). Replaces `Picker(.wheel)`, which writes
/// its selection only once the wheel has come to rest: a "Save set" tapped while it still spun
/// logged the value from before the spin, without any sign. This wheel writes the row under the
/// center line while it scrolls, and reports through `isMoving` until it has settled, so the
/// sheet keeps Save disabled meanwhile.
///
/// Plain `.viewAligned` snapping on a lazy stack; no custom scroll target behavior (CLAUDE.md,
/// #231/#253). Rows are frozen when the wheel appears, so a list that depends on the current
/// value (an off-grid weight, RPE's "—" row) can't shift under the finger mid-scroll; it is
/// rebuilt only when the selection is set from outside to a value the rows don't have ("Type").
///
/// Only a scroll by the athlete writes the selection: layout passes while the wheel is idle never
/// do, so opening the sheet can't change a staged value. A row the binding refuses (RPE "—") or
/// a settle off the selection scrolls back to the staged value.
struct SnapWheel<Value: Hashable>: View {
    let values: [Value]
    let label: (Value) -> String
    let accessibilityName: String
    @Binding var selection: Value
    @Binding var isMoving: Bool

    static var rowHeight: CGFloat { 38 }

    @State private var rows: [Value]
    @State private var position: Value?
    @State private var phase: ScrollPhase = .idle

    init(
        values: [Value], selection: Binding<Value>, isMoving: Binding<Bool>,
        accessibilityName: String, label: @escaping (Value) -> String
    ) {
        self.values = values
        self.label = label
        self.accessibilityName = accessibilityName
        _selection = selection
        _isMoving = isMoving
        _rows = State(initialValue: values)
        _position = State(initialValue: selection.wrappedValue)
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollViewReader { reader in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(rows, id: \.self) { value in
                        let distance = distanceFromCenter(value)
                        Text(verbatim: label(value))
                            .fontWeight(distance == 0 ? .semibold : .regular)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity)
                            .frame(height: Self.rowHeight)
                            .opacity(Self.opacity(atDistance: distance))
                            .id(value)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .contentMargins(.vertical, max(0, (proxy.size.height - Self.rowHeight) / 2), for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $position, anchor: .center)
            .onScrollPhaseChange { _, newPhase in
                phase = newPhase
                isMoving = newPhase != .idle
                if newPhase == .idle { settle() }
            }
            .onChange(of: position) { _, newValue in
                guard phase != .idle, let newValue, newValue != selection else { return }
                selection = newValue
            }
            .onChange(of: selection) { _, newValue in
                guard position != newValue else { return }
                if !rows.contains(newValue) { rows = values }
                position = newValue
            }
            // A row the lazy stack hasn't laid out yet lands two rows off the line (6 under it for
            // a staged 8), at the first scroll position and at a scroll to it alike. From there
            // the row is laid out, so a resting wheel that shows another row than the staged one
            // scrolls once more and lands on it (issue #1133: at the accessibility sizes the one
            // repair came too early).
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                (geometry.contentOffset.y + geometry.contentInsets.top) / Self.rowHeight
            } action: { _, rowUnderLine in
                centerSelection(reader, rowUnderLine: rowUnderLine)
            }
            .task(id: proxy.size.height) {
                guard phase == .idle else { return }
                reader.scrollTo(selection, anchor: .center)
                // Again when the rows around it stand, should no change of the offset tell.
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, phase == .idle else { return }
                reader.scrollTo(selection, anchor: .center)
            }
            .capyHaptic(.wheelDetent, trigger: position)
            // The chosen row as a quiet raised tile on the wheels' card (issue #957); the rows
            // around it fade by their distance instead of under a gradient mask.
            .background {
                RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
                    .fill(CapyTheme.surfaceRaised)
                    .frame(height: Self.rowHeight)
                    .padding(.horizontal, CapyTheme.space4)
            }
            .clipped()
            }
        }
        .onDisappear { isMoving = false }
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: accessibilityName))
        // The UI checks find a wheel by it (tools/ui-checks, `SetWheelTests`).
        .accessibilityIdentifier("wheel.\(accessibilityName)")
        .accessibilityValue(Text(verbatim: label(selection)))
        .accessibilityAdjustableAction { direction in
            guard let index = rows.firstIndex(of: selection) else { return }
            switch direction {
            case .increment: if index + 1 < rows.count { selection = rows[index + 1] }
            case .decrement: if index > 0 { selection = rows[index - 1] }
            @unknown default: break
            }
        }
    }

    /// A resting wheel shows the staged value: brings its row under the line when another is there.
    private func centerSelection(_ reader: ScrollViewProxy, rowUnderLine: CGFloat) {
        guard phase == .idle, let index = rows.firstIndex(of: selection),
              abs(rowUnderLine - CGFloat(index)) > 0.5 else { return }
        reader.scrollTo(selection, anchor: .center)
    }

    /// How many rows `value` sits from the one under the center line (the one in the athlete's
    /// hand while turning, else the selection).
    private func distanceFromCenter(_ value: Value) -> Int {
        let center = position ?? selection
        guard let index = rows.firstIndex(of: value), let centerIndex = rows.firstIndex(of: center) else {
            return value == center ? 0 : Int.max
        }
        return abs(index - centerIndex)
    }

    /// The mockup's fade: the chosen row full, its neighbours at 45 %, the next ones at 18 %.
    private static func opacity(atDistance distance: Int) -> Double {
        switch distance {
        case 0: 1
        case 1: 0.45
        case 2: 0.18
        default: 0.08
        }
    }

    /// The wheel came to rest: the row under the center line becomes the selection; a row the
    /// binding refuses, or a rest that drifted off the selection, scrolls back to the staged value.
    private func settle() {
        if let position, position != selection {
            selection = position
        }
        if position != selection {
            position = selection
        }
        growIfAtEnd()
    }

    /// The rows stop where they started (e.g. 30 reps, or 40 weight steps above the start); a
    /// wheel resting on its last row takes the rows the fresh list has beyond it, appended only,
    /// so nothing above the finger moves.
    private func growIfAtEnd() {
        guard let last = rows.last, selection == last,
              let index = values.firstIndex(of: last), index + 1 < values.count else { return }
        rows.append(contentsOf: values[(index + 1)...])
    }
}
