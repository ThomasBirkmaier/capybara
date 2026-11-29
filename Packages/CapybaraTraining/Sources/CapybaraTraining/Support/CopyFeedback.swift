import Foundation

/// Pure expiry rule for a generation-tokened "Copied" indicator: a tap starts a timer that
/// clears the indicator after a fixed delay, but a second tap on the same row before the first
/// timer fires must not let that stale timer clear the second tap's indicator early (issue
/// #323 — comparing only the copied field let a same-value re-tap be cut short to ~0.2s
/// instead of the full delay).
nonisolated public enum CopyFeedback {
    /// True when an expiring copy-confirmation may clear the indicator: only the most recent
    /// tap's timer owns it, so a superseded timer (an earlier generation) must not.
    public static func shouldClear(expiring generation: Int, current: Int) -> Bool {
        generation == current
    }
}
