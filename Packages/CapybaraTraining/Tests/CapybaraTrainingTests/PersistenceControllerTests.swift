import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining

/// Regression coverage for issue #88: a persistent-store load failure must surface via
/// `storageError` rather than silently falling back to a usable-looking in-memory container.
@MainActor
struct PersistenceControllerTests {
    private struct StubStoreError: Error {}

    @Test func sr_6851ece1_ak_ny7b_failedPersistentLoadRecordsErrorAndFallsBackToUsableInMemoryContainer() throws {
        let controller = PersistenceController { schema, config in
            if config.isStoredInMemoryOnly {
                return try ModelContainer(for: schema, configurations: [config])
            }
            throw StubStoreError()
        }

        #expect(controller.storageError != nil)

        // The fallback container must still be a working ModelContainer.
        let context = controller.container.mainContext
        let profile = AthleteProfile()
        profile.name = "Athlete"
        context.insert(profile)
        try context.save()

        #expect(try context.fetchCount(FetchDescriptor<AthleteProfile>()) == 1)
    }

    @Test func sr_6851ece1_ak_ny7b_healthyPersistentLoadRecordsNoError() throws {
        // Ignore the passed-in config and build in-memory regardless, so the "successful
        // persistent load" path is simulated without touching disk in a test.
        let controller = PersistenceController { schema, _ in
            let inMemoryConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            return try ModelContainer(for: schema, configurations: [inMemoryConfig])
        }

        #expect(controller.storageError == nil)
    }
}
