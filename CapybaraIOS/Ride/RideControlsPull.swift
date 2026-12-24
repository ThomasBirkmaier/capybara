import SwiftUI
import CapybaraTraining

/// Issue #1054: pulling the ride's cards far past their top or bottom edge and letting go hides
/// the ride's controls (or shows them again), like a pull to refresh. The phone ticks once when
/// the pull is far enough; the switch happens on letting go. The rule lives in the package
/// (`RideScreenChrome`); this only feeds it the scroll view's pull.
struct RideControlsPull: ViewModifier {
    @Binding var controlsHidden: Bool
    /// Only a running ride switches; before the start, at the end, while paused and with
    /// VoiceOver or Switch Control the controls stay.
    let canToggle: Bool

    @State private var pull = RideScreenChrome.Pull()
    @State private var isDragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            // The cards must give way to a pull even when they all fit on the screen (#484 only
            // let a too-long screen scroll).
            .scrollBounceBehavior(canToggle ? .always : .basedOnSize)
            .onScrollGeometryChange(for: Double.self) { geometry in
                RideScreenChrome.overscroll(
                    offsetY: geometry.contentOffset.y,
                    contentHeight: geometry.contentSize.height,
                    containerHeight: geometry.containerSize.height,
                    topInset: geometry.contentInsets.top,
                    bottomInset: geometry.contentInsets.bottom
                )
            } action: { _, distance in
                guard isDragging, canToggle else { return }
                if pull.moved(to: distance) {
                    CapyHaptics.play(.toggle)
                }
            }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting {
                    isDragging = true
                    return
                }
                guard isDragging else { return }
                isDragging = false
                if pull.released(), canToggle {
                    withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) {
                        controlsHidden.toggle()
                    }
                }
            }
    }
}

extension View {
    /// See `RideControlsPull`.
    func rideControlsPull(controlsHidden: Binding<Bool>, canToggle: Bool) -> some View {
        modifier(RideControlsPull(controlsHidden: controlsHidden, canToggle: canToggle))
    }
}
