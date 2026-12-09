import Foundation
import SwiftData
import Synchronization

/// Issue #894: whether changes the app couldn't save are waiting. `saveChanges()` only logs a
/// failure, so on a full iPhone every logged set looked saved until the app was ended and they
/// were gone. Each failed save records its context here and the context's next successful save
/// clears it; the app shows a lasting notice while any recorded context is still alive
/// (`hasUnsavedChanges`) and listens for `didChange`.
///
/// Only the failing context's own success clears it: a background context that saves fine says
/// nothing about the main context's changes still waiting. A short-lived context that failed and
/// was let go no longer counts once it is gone (nothing can save its changes any more), so the
/// notice can't stay for good.
nonisolated public enum SaveHealth {
    /// Posted (on the saving thread) when `hasUnsavedChanges` may have changed.
    public static let didChange = Notification.Name("CapybaraSaveHealthDidChange")

    /// A failed context, held weakly so a context let go drops out.
    nonisolated private final class Entry: @unchecked Sendable {
        let id: ObjectIdentifier
        weak var context: ModelContext?

        init(_ context: ModelContext) {
            id = ObjectIdentifier(context)
            self.context = context
        }

        var isAlive: Bool { context != nil }
    }

    nonisolated private struct State {
        var entries: [Entry] = []
        /// `hasUnsavedChanges` as last announced with `didChange`.
        var announced = false
    }

    private static let state = Mutex(State())
    private static let observesSaves = Mutex(false)

    /// True while a context that is still alive holds changes whose last save failed.
    public static var hasUnsavedChanges: Bool {
        state.withLock { state -> Bool in
            state.entries.removeAll { !$0.isAlive }
            return !state.entries.isEmpty
        }
    }

    /// Whether `context`'s last save failed.
    public static func isFailing(_ context: ModelContext) -> Bool {
        let id = ObjectIdentifier(context)
        return state.withLock { state -> Bool in state.entries.contains { $0.id == id && $0.isAlive } }
    }

    /// Starts clearing a context's failure when it saves by other means than `saveChanges()`
    /// (autosave, a plain `save()`), so the notice doesn't stay after what waited was stored.
    /// Safe to call more than once; the observer lives as long as the process.
    public static func observeOtherSaves() {
        let first = observesSaves.withLock { observing -> Bool in
            defer { observing = true }
            return !observing
        }
        guard first else { return }
        _ = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { note in
            if let context = note.object as? ModelContext { contextDidSave(context) }
        }
    }

    /// `context` saved: what waited in it is stored now.
    static func contextDidSave(_ context: ModelContext) {
        record(context, succeeded: true)
    }

    /// Records how `context`'s save ended.
    static func record(_ context: ModelContext, succeeded: Bool) {
        let id = ObjectIdentifier(context)
        let entry = succeeded ? nil : Entry(context)
        let changed = state.withLock { state -> Bool in
            // Gone contexts drop out; the id of a gone one may come back for a new context.
            state.entries.removeAll { !$0.isAlive || $0.id == id }
            if let entry { state.entries.append(entry) }
            let failing = !state.entries.isEmpty
            defer { state.announced = failing }
            return failing != state.announced
        }
        if changed { NotificationCenter.default.post(name: didChange, object: nil) }
    }
}
