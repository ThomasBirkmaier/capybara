import Foundation

/// Pure gate for the Start-tab minimized-session peek bar (issue #178): leaving the training
/// screen (issue #389: a pop, not a sheet dismiss) pauses the workout instead of ending it, and
/// Start surfaces a slim resumable bar for it. The bar shows only when there IS a paused/running
/// workout, the training session screen itself isn't on top of its stack (it would be redundant
/// chrome), and the athlete is looking at the Start tab (peek is Start-only, never
/// Planning/History/Settings).
nonisolated public enum SessionPeekResolver {
    public static func shouldShowPeek(
        state: ActiveWorkoutState?, isSessionPresented: Bool, isStartTab: Bool
    ) -> Bool {
        state != nil && !isSessionPresented && isStartTab
    }
}
