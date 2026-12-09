import Foundation
import SwiftData

/// Owns the app's single `ModelContainer` over the standalone training schema (10 models).
/// On a load failure (e.g. an incompatible store from an older build) it records the error and
/// falls back to an in-memory container so the app can render a blocking error UI rather than
/// crash or silently masquerade as a fresh, empty install.
@MainActor
public final class PersistenceController {
    /// Issue #894: replaced by `retryOpening()` when a failed store opens on a second try.
    public private(set) static var shared = PersistenceController(
        safetyCopyBuild: PersistenceController.runningBuild
    )

    public let container: ModelContainer
    /// Non-nil when the persistent store failed to load and `container` is an in-memory fallback.
    public let storageError: Error?

    /// The complete standalone training schema.
    public nonisolated static let schema = Schema([
        AthleteProfile.self,
        ExerciseCategory.self,
        Exercise.self,
        StrengthSnapshot.self,
        TrainingBlock.self,
        TrainingCycle.self,
        TrainingDay.self,
        PlannedExercise.self,
        LoggedSet.self,
        ExternalActivity.self
    ])

    /// Issue #894 (review D5): where the store lies, written out instead of left to SwiftData's
    /// default, so a later App Group (a widget) can't quietly move it and open an empty store.
    /// It is that default: `default.store` in Application Support.
    public nonisolated static var storeURL: URL {
        URL.applicationSupportDirectory.appending(path: "default.store")
    }

    /// The store files to hand out from the error screen: the store with its `-wal` and `-shm`.
    public nonisolated static var storeFiles: [URL] {
        StoreSafetyCopy.storeFiles(at: storeURL)
    }

    /// What tells one installed build from the next for `StoreSafetyCopy`: version, build number
    /// and the moment the app binary was written, so a reinstall of the same number counts too.
    public nonisolated static var runningBuild: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let written = Bundle.main.executableURL
            .flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            .map { String(Int($0.timeIntervalSince1970)) } ?? "?"
        return "\(version) (\(build)) \(written)"
    }

    /// Issue #894: the error screen's code, domain and number only (no user data).
    public nonisolated static func errorCode(_ error: any Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }

    /// Issue #894: opens the store again after it failed (the error screen's "Try again"). On
    /// success `shared` is the new controller and the app can carry on; on failure it stays as
    /// it was.
    @discardableResult
    public static func retryOpening() -> Bool {
        guard let next = reopened() else { return false }
        shared = next
        return true
    }

    /// A controller over the store opened anew; nil when it fails again.
    static func reopened(
        buildContainer: (Schema, ModelConfiguration) throws -> ModelContainer = {
            try ModelContainer(for: $0, configurations: [$1])
        }
    ) -> PersistenceController? {
        let next = PersistenceController(buildContainer: buildContainer)
        return next.storageError == nil ? next : nil
    }

    /// - Parameters:
    ///   - safetyCopyBuild: The running build; the store files are copied aside first when it is
    ///     new (`StoreSafetyCopy`). nil copies nothing (tests, a retry).
    ///   - buildContainer: Builds a `ModelContainer` for a given schema/configuration.
    ///     Defaults to the real `ModelContainer` initializer; overridable in tests to simulate a
    ///     persistent-store load failure without touching disk.
    public init(
        safetyCopyBuild: String? = nil,
        buildContainer: (Schema, ModelConfiguration) throws -> ModelContainer = {
            try ModelContainer(for: $0, configurations: [$1])
        }
    ) {
        let schema = Self.schema
        let storeURL = Self.storeURL
        // A fresh install has no Application Support folder yet; SwiftData's default made it,
        // with an explicit URL the app does.
        try? FileManager.default.createDirectory(
            at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        if let safetyCopyBuild {
            StoreSafetyCopy.makeIfNewBuild(storeURL: storeURL, build: safetyCopyBuild)
        }
        let persistentConfig = ModelConfiguration(schema: schema, url: storeURL)
        do {
            container = try buildContainer(schema, persistentConfig)
            storageError = nil
        } catch let persistentError {
            let fallbackConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            do {
                container = try buildContainer(schema, fallbackConfig)
                storageError = persistentError
            } catch {
                fatalError("Cannot create even an in-memory ModelContainer: \(persistentError)")
            }
        }
    }
}
