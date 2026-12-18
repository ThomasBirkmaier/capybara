import Foundation

/// What the athlete feels when a set goes in (issue #958): a firm tap for a saved set, a success
/// for the set that finishes its exercise. The set that finishes the whole session gets no set
/// cue; the session's finish speaks for it. Reopening a set, or a log that waits for the
/// take-over question, gets none. The app knows only how a cue feels (`CapyHaptics`).
nonisolated public enum SetLogCue: Equatable, Sendable {
    /// A set was saved and its exercise still has open sets.
    case setSaved
    /// The saved set was the exercise's last open one.
    case exerciseDone

    /// The cue after a tap on a set's Confirm or a quick log. `completing` says the set was open
    /// before; `isCompleted` whether it is logged now (false when the log waits for a question);
    /// `exerciseResolved` whether its exercise has no open set left; `finishesSession` whether the
    /// log finished the session.
    public static func after(
        completing: Bool, isCompleted: Bool, exerciseResolved: Bool, finishesSession: Bool
    ) -> SetLogCue? {
        guard completing, isCompleted, !finishesSession else { return nil }
        return exerciseResolved ? .exerciseDone : .setSaved
    }
}
