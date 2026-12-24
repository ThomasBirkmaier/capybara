import Foundation

/// When the Claude export goes into the exchange folder by itself (code review A10): never
/// without a folder; once the athlete picked one, after every change, so the folder stays up to
/// date for Claude. That keeps it a way out the athlete switches on by choosing the folder, like
/// the backup, and off by clearing it. Pure, so the rule is tested; `ClaudeExchangeController`
/// asks it after every save.
nonisolated public enum InterchangeExportSchedule {
    /// The quiet time after the last save before the export is written: a burst of edits gives
    /// one write.
    public static let debounce: Duration = .seconds(3)

    public enum AfterSave: Equatable, Sendable {
        /// No exchange folder is picked: nothing is written.
        case nothing
        /// A strength session or a ride is open: the change waits until it closes (performance
        /// review H2) or the app goes to the background.
        case waitForSessionEnd
        /// Written `debounce` after the last save.
        case writeAfterDebounce
    }

    /// What a saved change does to the export.
    public static func afterSave(folderPicked: Bool, sessionOpen: Bool) -> AfterSave {
        guard folderPicked else { return .nothing }
        return sessionOpen ? .waitForSessionEnd : .writeAfterDebounce
    }
}
