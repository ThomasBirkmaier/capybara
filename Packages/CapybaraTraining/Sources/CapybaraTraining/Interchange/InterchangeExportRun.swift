import Foundation

/// The Claude exchange's export state for Settings › Claude exchange (issue #497): whether a
/// write into the folder is running, and how the last one ended. Each write gets a token. A write
/// that hangs past its time limit frees the slot for a new attempt; if it still ends later, its
/// outcome counts only while no newer write was started, so it never overwrites a newer result.
///
/// Pure value logic — `ClaudeExchangeController` owns one and drives it from its write tasks.
nonisolated public struct InterchangeExportRun: Equatable, Sendable {

    /// How long a folder write may take before it counts as hung (iCloud file provider not
    /// answering). Generous: a large export with ride streams still writes in a few seconds.
    public static let timeLimit: Duration = .seconds(30)

    public enum Status: Equatable, Sendable {
        /// Nothing exported in this app run yet.
        case idle
        case exporting
        /// The files were written and found in the folder with the expected sizes.
        case succeeded(date: Date, summary: Summary)
        case failed(message: String)
        /// The folder didn't answer within `timeLimit`.
        case timedOut
    }

    /// What one successful run wrote (issue #507).
    public struct Summary: Equatable, Sendable {
        public var contextBytes: Int
        /// The history file's size when this run wrote it; nil when it was unchanged or deferred.
        public var historyBytes: Int?
        /// False while the history in the folder lags behind (written when the app goes to the
        /// background or on "Export now").
        public var historyCurrent: Bool

        public init(contextBytes: Int, historyBytes: Int?, historyCurrent: Bool) {
            self.contextBytes = contextBytes
            self.historyBytes = historyBytes
            self.historyCurrent = historyCurrent
        }
    }

    /// Identifies one write; handed back with its outcome.
    public struct Token: Equatable, Sendable {
        fileprivate let value: Int
    }

    public private(set) var status: Status = .idle
    private var current: Int?
    private var issued = 0

    public init() {}

    /// A write is in flight (not yet finished, failed or timed out).
    public var isWriting: Bool { current != nil }

    /// Starts a new write and returns its token. Only call while `!isWriting`.
    public mutating func begin() -> Token {
        issued += 1
        current = issued
        status = .exporting
        return Token(value: issued)
    }

    /// Records the outcome of the write `token`. Returns `false` (and changes nothing) when a
    /// newer write was started since — the outcome of a timed-out write that ends late still
    /// counts as long as it is the latest one.
    @discardableResult
    public mutating func finish(_ token: Token, succeededAt date: Date, summary: Summary) -> Bool {
        guard counts(token) else { return false }
        current = nil
        status = .succeeded(date: date, summary: summary)
        return true
    }

    /// Records a failed write `token`; `false` when a newer write was started since.
    @discardableResult
    public mutating func fail(_ token: Token, message: String) -> Bool {
        guard counts(token) else { return false }
        current = nil
        status = .failed(message: message)
        return true
    }

    /// The time limit for `token` passed. Marks it timed out and frees the slot for a new write
    /// when it is still running; `false` when it already ended.
    @discardableResult
    public mutating func timeOut(_ token: Token) -> Bool {
        guard current == token.value else { return false }
        current = nil
        status = .timedOut
        return true
    }

    /// The token's outcome may be recorded: it is the running write, or the latest one and none
    /// is running (it timed out).
    private func counts(_ token: Token) -> Bool {
        current == token.value || (current == nil && token.value == issued)
    }

    /// A failure that happened before any write started (no folder, export couldn't be built).
    /// Ignored while a write is in flight — its own outcome follows.
    public mutating func failWithoutWrite(message: String) {
        guard current == nil else { return }
        status = .failed(message: message)
    }
}
