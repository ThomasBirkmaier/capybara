import SwiftUI

/// Issue #1092: what is pressed gives way at once, like a real key. Under the finger a button, a
/// card or a row draws back to 97 % in the first frame and springs back with the one spring when
/// the finger lifts. No haptic: an ordinary tap stays silent, so the moments in `CapyHaptics` keep
/// their meaning. Reduce Motion keeps only the fade.
extension View {
    /// The press of a control drawn by its own button style (`dims` adds the fade that
    /// `PlainButtonStyle` would otherwise give).
    func capyPressed(_ isPressed: Bool, dims: Bool = true) -> some View {
        modifier(CapyPressEffect(isPressed: isPressed, dims: dims))
    }
}

/// The app's button style for anything that isn't a tinted button: like `.plain` the label is
/// drawn as it is and greys out when disabled, and a press fades it a little and gives way like a
/// real key. (`PlainButtonStyle` is a primitive style, so it can't be wrapped here.)
struct CapyPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        CapyPressBody(configuration: configuration)
    }
}

private struct CapyPressBody: View {
    let configuration: ButtonStyleConfiguration

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            // As `.plain`: what the label doesn't colour itself is drawn in the primary colour,
            // not the tint a custom style would otherwise give it.
            .foregroundStyle(.primary)
            .opacity(isEnabled ? 1 : CapyTheme.disabledOpacity)
            .capyPressed(configuration.isPressed)
    }
}

extension ButtonStyle where Self == CapyPressStyle {
    /// See `CapyPressStyle`.
    static var capyPress: CapyPressStyle { CapyPressStyle() }
}

private struct CapyPressEffect: ViewModifier {
    let isPressed: Bool
    let dims: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        // In at once, out with the one spring, so the control settles like a key let go. The
        // animation reaches only the press's scale and fade, never what the action changes in
        // the label at the same moment.
        content.animation(isPressed ? CapyTheme.Motion.tap : CapyTheme.Motion.move) { label in
            label
                .scaleEffect(isPressed && !reduceMotion ? CapyTheme.pressScale : 1)
                .opacity(isPressed && (dims || reduceMotion) ? (reduceMotion ? 0.6 : 0.88) : 1)
        }
    }
}
