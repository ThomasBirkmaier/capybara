import Foundation
import SwiftData

/// Owns the app's single `ModelContainer` over the standalone training schema (10 models).
/// On a load failure (e.g. an incompatible store from an older build) it records the error and
/// falls back to an in-memory container so the app can render a blocking error UI rather than
/// crash or silently masquerade as a fresh, empty install.
@MainActor
public final class PersistenceController {
    public static let shared = PersistenceController()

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

    /// - Parameter buildContainer: Builds a `ModelContainer` for a given schema/configuration.
    ///   Defaults to the real `ModelContainer` initializer; overridable in tests to simulate a
    ///   persistent-store load failure without touching disk.
    public init(
        buildContainer: (Schema, ModelConfiguration) throws -> ModelContainer = {
            try ModelContainer(for: $0, configurations: [$1])
        }
    ) {
        let schema = Self.schema
        let persistentConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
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
