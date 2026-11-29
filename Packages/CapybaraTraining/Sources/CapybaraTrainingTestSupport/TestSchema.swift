import Foundation
import SwiftData
import CapybaraTraining

/// Shared schema for package test containers — reuses the production schema
/// (`PersistenceController.schema`, the full standalone training schema; partial schemas crash
/// SwiftData) so the two never drift apart. Keep the returned container in scope
/// (`let container = …`) or the context use-after-frees.
public enum TestSchema {
    public static let all = PersistenceController.schema

    @MainActor
    public static func makeContainer() throws -> ModelContainer {
        let config = ModelConfiguration(schema: all, isStoredInMemoryOnly: true)
        return try ModelContainer(for: all, configurations: [config])
    }
}
