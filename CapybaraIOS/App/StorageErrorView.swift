import SwiftUI
import CapybaraTraining

/// Blocking error screen shown when the persistent SwiftData store failed to open. Nothing is
/// lost — the app stops here instead of quietly starting fresh against a throwaway in-memory
/// store and seeding an empty library on top of it.
///
/// Issue #894 (review D1): it no longer ends there. It says what to do and above all not to
/// delete the app (that would really lose the data), shows a code to pass on, tries again, and
/// hands out the store files through the share sheet, on the athlete's own tap.
struct StorageErrorView: View {
    let error: Error?
    /// Opens the store again; true when it worked (the app then leaves this screen).
    let retry: () -> Bool

    @State private var retryFailed = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.space16) {
                Label("Your training data couldn't be opened", systemImage: "exclamationmark.triangle.fill")
                    .font(.capyCardTitle)
                    .foregroundStyle(CapyTheme.cautionText)
                Text("Nothing was deleted. Your training data is still on this iPhone.")
                    .font(.capyRowTitle.weight(.semibold))
                    .foregroundStyle(CapyTheme.ink)
                Text("Don't delete Capybara: that would delete your data with it.")
                    .font(.capyRowTitle.weight(.semibold))
                    .foregroundStyle(CapyTheme.ink)
                VStack(alignment: .leading, spacing: CapyTheme.space8) {
                    Text("Try this:")
                        .font(.capyLabel.weight(.semibold))
                    Text("• Free up storage on your iPhone, then tap Try again.")
                    Text("• Close Capybara completely and open it again.")
                    Text("• Update Capybara to the newest version.")
                    Text("• If nothing helps, share the data files and keep them safe.")
                }
                .font(.capyLabel)
                .foregroundStyle(CapyTheme.muted)
                if let error {
                    Text("Error code: \(PersistenceController.errorCode(error))")
                        .font(.capyCaption.monospaced())
                        .foregroundStyle(CapyTheme.muted)
                        .textSelection(.enabled)
                }
                if retryFailed {
                    Text("It still couldn't be opened.")
                        .font(.capyLabel)
                        .foregroundStyle(CapyTheme.cautionText)
                }
                Button {
                    retryFailed = !retry()
                } label: {
                    Text("Try again")
                        .font(.capyLabel.weight(.semibold))
                        // A caution wash with its readable text color, not a full caution fill.
                        .foregroundStyle(CapyTheme.cautionText)
                        .padding(.horizontal, CapyTheme.space16)
                        .frame(minHeight: CapyTheme.minTarget)
                        .background(
                            RoundedRectangle(cornerRadius: CapyTheme.radiusControlFiligree, style: .continuous)
                                .fill(CapyTheme.caution.opacity(0.14))
                        )
                }
                .buttonStyle(.capyPress)
                let files = PersistenceController.storeFiles
                if !files.isEmpty {
                    ShareLink(items: files) {
                        Label("Share data files", systemImage: "square.and.arrow.up")
                            .font(.capyLabel.weight(.semibold))
                            .frame(minHeight: CapyTheme.minTarget)
                    }
                }
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.vertical, CapyTheme.space24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(CapyTheme.background)
        // The iPhone may have been locked when iOS started the app (the files are then still
        // encrypted): coming to the front tries again on its own.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { _ = retry() }
        }
    }
}
