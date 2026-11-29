import Foundation
import OSLog
import SwiftData

public extension ModelContainer {
    /// Reads every `Model` again in the main context (issue #692). A model the main context
    /// already holds keeps the values it was read with when another `ModelContext` saves; only a
    /// new fetch brings the stored ones. An importer that saved in a context of its own calls
    /// this for the kinds of models it changed, so the running app, its next backup and its next
    /// export show at once what was stored.
    ///
    /// A failure is only logged: the import itself is stored either way.
    @MainActor
    func rereadInMainContext<Model: PersistentModel>(_ type: Model.Type) {
        do {
            _ = try mainContext.fetch(FetchDescriptor<Model>())
        } catch {
            let detail = error.localizedDescription
            Logger.persistence.error(
                "Reading \(String(describing: type), privacy: .public) again failed: \(detail)"
            )
        }
    }
}
