import SwiftUI
import CapybaraTraining

/// Issue #894: mirrors `SaveHealth` on the main actor, so a view can show while changes the app
/// couldn't save are waiting.
@Observable @MainActor final class SaveHealthMonitor {
    static let shared = SaveHealthMonitor()

    private(set) var hasUnsavedChanges = SaveHealth.hasUnsavedChanges
    @ObservationIgnored private var observer: MainQueueObserver?

    private init() {
        SaveHealth.observeOtherSaves()
        observer = MainQueueObserver(SaveHealth.didChange) { [weak self] in self?.refresh() }
    }

    /// Reads the state again (a failed context that was let go drops out without a notice).
    func refresh() {
        hasUnsavedChanges = SaveHealth.hasUnsavedChanges
    }
}

/// Issue #894: lasting notices above every tab (and the training screen pushed on one) for the
/// two failures nothing else would show outside Settings: changes the app couldn't save, and a
/// backup that hasn't succeeded for days although a folder is set up.
struct StorageNotices: ViewModifier {
    let backup: TrainingBackupController

    @Environment(ClaudeExchangeController.self) private var exchange
    @State private var saveHealth = SaveHealthMonitor.shared
    /// Issue #1098: "Open Backup" shows the Backup page itself, which says why.
    @State private var showsBackup = false
    @State private var backupOverdue = false
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: CapyTheme.space8) {
                    if saveHealth.hasUnsavedChanges {
                        StorageNoticeBand(
                            title: String(localized: "Changes couldn't be saved"),
                            message: String(localized: """
                                Your iPhone may be out of storage. Free up some space and keep \
                                Capybara open; it saves again with your next change.
                                """)
                        )
                    } else if backupOverdue {
                        StorageNoticeBand(
                            title: String(localized: "Backup isn't working"),
                            message: String(
                                localized: "Your changes of the last days aren't in the backup folder yet."
                            ),
                            actionTitle: String(localized: "Open Backup"),
                            action: { showsBackup = true }
                        )
                    }
                }
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.vertical, saveHealth.hasUnsavedChanges || backupOverdue ? CapyTheme.space8 : 0)
                .background(CapyTheme.background)
            }
            .sheet(isPresented: $showsBackup) {
                NavigationStack {
                    BackupScreen()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showsBackup = false }
                            }
                        }
                }
                .environment(backup)
                .environment(exchange)
            }
            .onAppear { backupOverdue = backup.isOverdue }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                saveHealth.refresh()
                backupOverdue = backup.isOverdue
            }
            .onChange(of: backup.lastBackupAt) { _, _ in backupOverdue = backup.isOverdue }
            .onChange(of: backup.lastError) { _, _ in backupOverdue = backup.isOverdue }
            .onChange(of: backup.isBackingUp) { _, _ in backupOverdue = backup.isOverdue }
    }
}

/// One notice in the hint band's look (design language: `caution` at 10 %, the card radius, title in
/// `cautionText`), with at most one action.
private struct StorageNoticeBand: View {
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            Label(title, systemImage: "exclamationmark.triangle.fill")
                .font(.capyCardTitle)
                .foregroundStyle(CapyTheme.cautionText)
            Text(message)
                .font(.capyLabel)
                .foregroundStyle(CapyTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.capyLabel.weight(.semibold))
                        // A caution wash, not a full fill: no louder than the screen's primary.
                        .foregroundStyle(CapyTheme.cautionText)
                        .padding(.horizontal, CapyTheme.space16)
                        .frame(minHeight: CapyTheme.minTarget)
                        .background(
                            RoundedRectangle(cornerRadius: CapyTheme.radiusControlInCard, style: .continuous)
                                .fill(CapyTheme.caution.opacity(0.14))
                        )
                }
                .buttonStyle(.capyPress)
            }
        }
        .padding(CapyTheme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .capyCardBackground(CapyTheme.caution.opacity(0.10))
        .accessibilityElement(children: .contain)
    }
}

extension View {
    /// Issue #894: see `StorageNotices`.
    func storageNotices(backup: TrainingBackupController) -> some View {
        modifier(StorageNotices(backup: backup))
    }
}
