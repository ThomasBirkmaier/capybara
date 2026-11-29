import SwiftUI

/// Blocking error screen shown when the persistent SwiftData store failed to open. Nothing is
/// lost — the app stops here instead of quietly starting fresh against a throwaway in-memory
/// store and seeding an empty library on top of it.
struct StorageErrorView: View {
    let error: Error?

    var body: some View {
        VStack(spacing: 8) {
            ContentUnavailableView(
                "Your training data couldn't be opened",
                systemImage: "exclamationmark.triangle",
                description: Text(
                    "Nothing was deleted. The app stopped instead of starting over with an empty library."
                )
            )
            #if DEBUG
            if let error {
                Text(error.localizedDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            }
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CapyTheme.background)
    }
}
