import SwiftUI

// The one ambient motion (design language §8): the live dot's ring. It reads Reduce Motion and
// then draws nothing.

extension View {
    /// An expanding ring behind a live dot, every 2 s. Draws nothing under Reduce Motion.
    func capyPulse(_ active: Bool = true, color: Color = .white, size: CGFloat = 7) -> some View {
        modifier(CapyPulse(active: active, color: color, size: size))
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
