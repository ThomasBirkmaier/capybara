import SwiftUI
import CapybaraTraining

/// Horizontal swipe actions for rows outside a `List` (swipe-right = primary/complete,
/// swipe-left = destructive/remove). Attached as `.simultaneousGesture` so the surrounding
/// ScrollView's vertical pan is never blocked; an axis lock decides on the first movement
/// whether the drag belongs to the row (horizontal) or the scroll (vertical). Left swipes
/// follow the finger across the whole row (Apple-Mail-style): past `fullSwipeFraction` of
/// the width the release reports a full swipe (`isFullSwipe == true`), a shorter one past
/// the threshold a partial swipe; the caller decides whether either asks first (the
/// training screen asks for both, issue #828). If the SwiftUI feel ever proves insufficient, the escape hatch is
/// `UIGestureRecognizerRepresentable` wrapping a `UIPanGestureRecognizer` with a velocity
/// direction check. Issue #1092: the drag clicks where letting go starts to act and knocks where
/// it acts in full (`TouchDetent`), and the revealed symbol grows there, so the athlete feels and
/// sees the point without looking for it.
struct SwipeableRow<Content: View>: View {
    var rightSystemImage = "checkmark.circle.fill"
    var rightTint: Color = CapyTheme.success
    var leftSystemImage = "trash.fill"
    var leftTint: Color = CapyTheme.destructive
    /// Custom drag gestures are invisible to VoiceOver — callers that want the two swipe
    /// outcomes reachable non-gesturally supply a label for one or both; a nil label omits
    /// that action entirely (e.g. a right swipe that is a no-op for this caller). Declared
    /// ahead of the closure properties so multiple-trailing-closure call sites stay valid.
    var rightActionLabel: String?
    var leftActionLabel: String?
    let onSwipeRight: () -> Void
    let onSwipeLeft: (_ isFullSwipe: Bool) -> Void
    @ViewBuilder var content: Content

    private enum DragAxis {
        case horizontal
        case vertical
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offsetX: CGFloat = 0
    @State private var rowWidth: CGFloat = 0
    @State private var axis: DragAxis?
    /// Issue #1092: the detents of the drag to the left (remove) and to the right (complete).
    @State private var leftDetent = TouchDetent.Drag.row(width: 0, towardFull: true)
    @State private var rightDetent = TouchDetent.Drag.row(width: 0, towardFull: false)

    private let threshold = CGFloat(TouchDetent.rowThreshold)
    /// Fraction of the row width beyond which a left swipe counts as a full swipe.
    private let fullSwipeFraction = CGFloat(TouchDetent.rowFullFraction)

    var body: some View {
        accessibleContent(
            content
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.width
                } action: { width in
                    rowWidth = width
                    leftDetent = .row(width: Double(width), towardFull: true)
                }
                .offset(x: offsetX)
                .background(alignment: .leading) {
                    revealIcon(rightSystemImage, tint: rightTint, visible: offsetX > 12, armed: rightDetent.level > 0)
                }
                .background(alignment: .trailing) {
                    revealIcon(leftSystemImage, tint: leftTint, visible: offsetX < -12, armed: leftDetent.level > 0)
                }
                .simultaneousGesture(dragGesture)
        )
    }

    /// Exposes the two swipe outcomes as named accessibility actions so VoiceOver users have a
    /// non-gestural path to whatever the drag gesture would otherwise trigger. A left-swipe
    /// action always acts as a full swipe (no confirmation) since there is no "act on release
    /// past the threshold" concept for a discrete accessibility action.
    @ViewBuilder
    private func accessibleContent(_ view: some View) -> some View {
        switch (rightActionLabel, leftActionLabel) {
        case let (right?, left?):
            view
                .accessibilityAction(named: Text(right)) { onSwipeRight() }
                .accessibilityAction(named: Text(left)) { onSwipeLeft(true) }
        case let (right?, nil):
            view.accessibilityAction(named: Text(right)) { onSwipeRight() }
        case let (nil, left?):
            view.accessibilityAction(named: Text(left)) { onSwipeLeft(true) }
        case (nil, nil):
            view
        }
    }

    private func revealIcon(_ systemImage: String, tint: Color, visible: Bool, armed: Bool) -> some View {
        Image(systemName: systemImage)
            .font(.title3)
            .foregroundStyle(tint)
            // Issue #1092: past the point where letting go acts, the symbol grows a little.
            .scaleEffect(armed && !reduceMotion ? 1.25 : 1)
            .animation(reduceMotion ? nil : CapyTheme.Motion.tap, value: armed)
            // Issue #956: the revealed symbol stands at the card's text inset.
            .padding(.horizontal, CapyTheme.textInset)
            .opacity(visible ? 1 : 0)
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 15)
            .onChanged { value in
                if axis == nil {
                    axis = abs(value.translation.width) > abs(value.translation.height)
                        ? .horizontal : .vertical
                }
                guard axis == .horizontal else { return }
                offsetX = rubberBanded(value.translation.width)
                feelDetents(value.translation.width)
            }
            .onEnded { value in
                defer {
                    axis = nil
                    leftDetent.released()
                    rightDetent.released()
                }
                guard axis == .horizontal else { return }
                let translation = value.translation.width
                if translation > threshold {
                    onSwipeRight()
                } else if isFullSwipe(translation) {
                    // Mail-style full swipe, reported as such. The row itself always
                    // springs back below — the caller removes it from the underlying list, so
                    // it animates out by leaving the tree rather than by sliding off-screen.
                    onSwipeLeft(true)
                } else if translation < -threshold {
                    onSwipeLeft(false)
                }
                withAnimation(CapyTheme.Motion.move) { offsetX = 0 }
            }
    }

    /// Issue #1092: plays the detent the drag just crossed. A right swipe is felt only where it
    /// does something (a caller with no right action leaves its label nil).
    private func feelDetents(_ translation: CGFloat) {
        if leftActionLabel != nil, let cue = leftDetent.moved(to: Double(max(0, -translation))) {
            CapyHaptics.play(CapyHaptics.moment(for: cue))
        }
        if rightActionLabel != nil, let cue = rightDetent.moved(to: Double(max(0, translation))) {
            CapyHaptics.play(CapyHaptics.moment(for: cue))
        }
    }

    private func isFullSwipe(_ translation: CGFloat) -> Bool {
        rowWidth > 0 && translation < -rowWidth * fullSwipeFraction
    }

    /// Right swipes follow up to the trigger threshold, then progressively stiffer.
    /// Left swipes follow the finger 1:1 across the whole row so a full swipe is reachable.
    private func rubberBanded(_ translation: CGFloat) -> CGFloat {
        if translation < 0 {
            return max(translation, -max(rowWidth, threshold))
        }
        return translation <= threshold
            ? translation
            : threshold + (translation - threshold) * 0.3
    }
}
