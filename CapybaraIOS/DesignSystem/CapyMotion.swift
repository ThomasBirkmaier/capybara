import SwiftUI

// Ambient motion modifiers (issue #525), the language of the ride view: the current item
// breathes, the live dot pulses, lines draw in, bars grow when they appear. Each one reads
// Reduce Motion and then shows its static end state, never a half-finished frame.

extension View {
    /// The current item breathes: its opacity eases between 1 and `low` every 3.2 s.
    /// `active` false (or Reduce Motion) holds it at full opacity.
    func capyBreathe(_ active: Bool = true, low: Double = 0.55) -> some View {
        modifier(CapyBreathe(active: active, low: low))
    }

    /// An expanding ring behind a live dot, every 2 s. Draws nothing under Reduce Motion.
    func capyPulse(_ active: Bool = true, color: Color = .white, size: CGFloat = 7) -> some View {
        modifier(CapyPulse(active: active, color: color, size: size))
    }

    /// Reveals the view from its leading edge over 1.4 s when it appears (chart lines).
    func capyDrawIn() -> some View {
        modifier(CapyDrawIn())
    }

    /// Grows the view from its `anchor` edge when it appears (bars). `index` staggers
    /// siblings by 50 ms.
    func capyGrowIn(index: Int = 0, anchor: UnitPoint = .bottom) -> some View {
        modifier(CapyGrowIn(index: index, anchor: anchor))
    }
}

extension View {
    /// Review L44: digits roll to a new value; under Reduce Motion they change in place.
    func capyNumericText(value: Double? = nil, countsDown: Bool = false) -> some View {
        modifier(CapyNumericText(value: value, countsDown: countsDown))
    }

    /// Review L44: `animation` for changes of `value`, none under Reduce Motion.
    func capyAnimation<Value: Equatable>(_ animation: Animation?, value: Value) -> some View {
        modifier(CapyReducibleAnimation(animation: animation, value: value))
    }
}

private struct CapyNumericText: ViewModifier {
    let value: Double?
    let countsDown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let rolling: ContentTransition = value.map { .numericText(value: $0) } ?? .numericText(countsDown: countsDown)
        return content.contentTransition(reduceMotion ? .identity : rolling)
    }
}

private struct CapyReducibleAnimation<Value: Equatable>: ViewModifier {
    let animation: Animation?
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

extension AnyTransition {
    /// Hint bands slide in from the top and fade; Reduce Motion keeps only the fade.
    static func capyHint(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity)
    }

    /// Issue #961: a card that answers an action from the bottom of the screen (the rest card)
    /// slides in from the bottom edge and out again; Reduce Motion keeps only the fade.
    static func capyFromBottom(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
    }

    /// Issue #961: text that advances to the next item (a ride's segment name) pushes in from
    /// below while the old one leaves upward; Reduce Motion keeps only the fade.
    static func capyAdvance(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .push(from: .bottom)
    }
}

private struct CapyBreathe: ViewModifier {
    let active: Bool
    let low: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dimmed = false

    func body(content: Content) -> some View {
        content
            .opacity(running && dimmed ? low : 1)
            .onAppear(perform: restart)
            .onChange(of: running) { restart() }
    }

    private var running: Bool { active && !reduceMotion }

    private func restart() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { dimmed = false }
        guard running else { return }
        withAnimation(CapyTheme.Motion.breathe) { dimmed = true }
    }
}

private struct CapyPulse: ViewModifier {
    let active: Bool
    let color: Color
    let size: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false

    func body(content: Content) -> some View {
        content
            .background {
                if running {
                    Circle()
                        .stroke(color.opacity(expanded ? 0 : 0.5), lineWidth: 1)
                        .frame(width: expanded ? size + 9 : size, height: expanded ? size + 9 : size)
                        .allowsHitTesting(false)
                }
            }
            .onAppear(perform: restart)
            .onChange(of: running) { restart() }
    }

    private var running: Bool { active && !reduceMotion }

    private func restart() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { expanded = false }
        guard running else { return }
        withAnimation(CapyTheme.Motion.pulse) { expanded = true }
    }
}

private struct CapyDrawIn: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .mask(alignment: .leading) {
                // Reaches past the view's frame, so marks sitting on its edge (a point at the
                // top of a chart's domain, a line's round cap) aren't cut in half. The scale
                // anchors on the frame's leading edge, so the reveal still starts from nothing.
                Rectangle()
                    .padding(-CapyTheme.space12)
                    .scaleEffect(x: reduceMotion ? 1 : revealed, y: 1, anchor: .leading)
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(CapyTheme.Motion.drawIn) { revealed = 1 }
            }
    }
}

private struct CapyGrowIn: ViewModifier {
    let index: Int
    let anchor: UnitPoint

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false

    func body(content: Content) -> some View {
        let scale: CGFloat = reduceMotion || grown ? 1 : 0.001
        content
            .scaleEffect(
                x: anchor == .leading || anchor == .trailing ? scale : 1,
                y: anchor == .top || anchor == .bottom ? scale : 1,
                anchor: anchor
            )
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(CapyTheme.Motion.growIn(index: index)) { grown = true }
            }
    }
}
