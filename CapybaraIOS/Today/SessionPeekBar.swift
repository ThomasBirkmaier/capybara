import SwiftUI
import CapybaraTraining

/// Slim, dimmed "mini player" for a minimized-but-still-running training session (issue #178):
/// swiping the full session sheet down pauses the stopwatch and drops this bar above the tab
/// bar on Start — tapping it, or swiping up on it, resumes exactly where it left off. Deliberately
/// quiet (design north star: no gradient, no badge, no pulsing) — the loud Start/Finish gradient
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
                    .font(.subheadline.weight(.medium))
                Text(elapsedText)
                    .font(.capyNum)
                Spacer(minLength: 0)
                Text(String(localized: "Resume"))
                    .font(.capyLabel)
                    .foregroundStyle(.white.opacity(0.6))
                Image(systemName: "chevron.up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.6))
            }
            // The scrim fill is a fixed dark wash in BOTH schemes, so the foreground must be
            // fixed light too — `.secondary` would resolve dark-on-dark in light mode (~2.9:1,
            // below WCAG AA).
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, CapyTheme.space16)
            .padding(.vertical, CapyTheme.space12)
            .frame(minHeight: CapyTheme.minTarget)
            .background(CapyTheme.scrim, in: Capsule())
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
