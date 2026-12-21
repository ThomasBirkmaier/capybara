import SwiftUI
import CapybaraTraining

/// Slim, quiet "mini player" for a minimized-but-still-running training session (issue #178):
/// swiping the full session sheet down pauses the stopwatch and drops this bar above the tab
/// bar on Start — tapping it, or swiping up on it, resumes exactly where it left off. Deliberately
/// quiet (design north star: no accent fill, no badge, no pulsing) — the Start/Finish primary
/// belongs to the session itself, not to this reminder that one is paused.
struct SessionPeekBar: View {
    let state: ActiveWorkoutState
    let onResume: () -> Void

    @State private var dragOffset: CGFloat = 0
    /// Past this many points of upward drag, releasing resumes (mirrors the session sheet's own
    /// swipe-to-dismiss threshold feel — deliberate, not a hair-trigger).
    private let resumeDragThreshold: CGFloat = -40

    private var elapsedText: String {
        IOSFormat.stopwatch(state.elapsed(at: Date()))
    }

    var body: some View {
        Button(action: onResume) {
            HStack(spacing: CapyTheme.space12) {
                Image(systemName: "stopwatch")
                    .font(.capyLabel.weight(.medium))
                    .foregroundStyle(CapyTheme.muted)
                Text(elapsedText)
                    .font(.capyNum)
                    .foregroundStyle(CapyTheme.ink)
                Spacer(minLength: 0)
                Text(String(localized: "Resume"))
                    .font(.capyLabel)
                    .foregroundStyle(CapyTheme.muted)
                Image(systemName: "chevron.up")
                    .font(.capyCaption.weight(.semibold))
                    .foregroundStyle(CapyTheme.faint)
            }
            .padding(.horizontal, CapyTheme.space16)
            .padding(.vertical, CapyTheme.space12)
            .frame(minHeight: CapyTheme.minTarget)
            // Flat on `surface` with the 0.5 pt hairline like every card (§4); a floating control,
            // so the control radius (14) rather than a capsule.
            .background(CapyTheme.surface, in: CapyTheme.controlShape)
            .overlay(CapyTheme.controlShape.strokeBorder(CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth))
        }
        .buttonStyle(.plain)
        .offset(y: dragOffset)
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { value in
                    dragOffset = min(0, value.translation.height)
                }
                .onEnded { value in
                    if value.translation.height <= resumeDragThreshold {
                        onResume()
                    }
                    withAnimation(CapyTheme.Motion.tap) { dragOffset = 0 }
                }
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: "Resume training"))
        .accessibilityValue(elapsedText)
        .accessibilityAddTraits(.isButton)
    }
}
