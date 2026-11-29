import Foundation
import OSLog

/// Where an unfinished ride's recording lives (issue #449): one small file per day in
/// Application Support, written every 30 s of riding and whenever the ride screen goes away or
/// the app goes to the background, so an app kill loses at most that much. Kept out of SwiftData
/// on purpose: saving the store every few seconds would re-run every save observer (the Claude
/// exchange export among them), and a finished ride's earlier recording on the day must survive
/// a new start that is then discarded. `RideDayActions.finish` moves the recording onto the day.
nonisolated public struct RideRecordingStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// `Application Support/RideRecordings`.
    public static func standard() -> RideRecordingStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return RideRecordingStore(directory: base.appending(path: "RideRecordings", directoryHint: .isDirectory))
    }

    #if os(iOS)
    // Writable with the screen locked once the phone was unlocked after booting.
    private static let writeOptions: Data.WritingOptions = [
        .atomic, .completeFileProtectionUntilFirstUserAuthentication
    ]
    #else
    private static let writeOptions: Data.WritingOptions = [.atomic]
    #endif

    private func url(for dayID: UUID) -> URL {
        directory.appending(path: "\(dayID.uuidString).ride", directoryHint: .notDirectory)
    }

    public func load(dayID: UUID) -> RideSamples? {
        guard let data = try? Data(contentsOf: url(for: dayID)) else { return nil }
        return RideSamples(data: data)
    }

    /// Writes atomically, readable while the phone is locked after its first unlock. Returns
    /// whether it worked; a failure is logged.
    @discardableResult
    public func save(_ samples: RideSamples, dayID: UUID) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try samples.encoded().write(to: url(for: dayID), options: Self.writeOptions)
            return true
        } catch {
            Logger.persistence.error("Ride recording not saved: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    public func delete(dayID: UUID) {
        try? FileManager.default.removeItem(at: url(for: dayID))
    }
}
