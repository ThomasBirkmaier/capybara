import Foundation

/// Exports and share files started by a tap. The build reads all of SwiftData on the main actor
/// and can hold it for a few seconds with years of data (#702), so a tap first lets the screen
/// draw its spinner, then builds. Without that the tap froze the screen with no sign of work.
extension ClaudeExchangeController {
    /// What a tap started that is still waiting for its build, before any write began.
    enum Preparation: Equatable {
        case export
        case share
    }

    /// An export or share file is being built or written: the buttons show a spinner and wait.
    var isBusy: Bool { preparing != nil || isWriting }

    /// "Export now" from a button: shows the spinner before the build holds the main actor, then
    /// exports as `exportNow()` does. Without this the tap froze the screen with no sign of work.
    func exportOnRequest() {
        guard isEnabled, preparing == nil else { return }
        guard !isWriting else {
            exportNow()
            return
        }
        preparing = .export
        Task { [weak self] in
            await Self.letTheScreenDraw()
            guard let self else { return }
            // Cleared in the same turn the build starts in, so no frame shows the button idle.
            preparing = nil
            exportNow()
        }
    }

    /// `makeShareFile` from a button, with the spinner showing before the build starts.
    func shareFileOnRequest(profileID: UUID? = nil) async -> URL? {
        guard isEnabled, preparing == nil else { return nil }
        preparing = .share
        defer { preparing = nil }
        await Self.letTheScreenDraw()
        return makeShareFile(profileID: profileID)
    }

    /// Gives SwiftUI a frame to draw the spinner. Once drawn, it keeps turning while the main
    /// actor is busy (Core Animation runs it outside the app's main thread).
    private static func letTheScreenDraw() async {
        try? await Task.sleep(for: .milliseconds(60))
    }
}
