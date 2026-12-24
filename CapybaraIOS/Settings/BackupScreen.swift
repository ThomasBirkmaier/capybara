import SwiftUI
import CapybaraTraining

/// Settings › Backup (issue #558): the folder `TrainingBackupController` keeps the automatic
/// backup in, when it last wrote, and restoring one. Deliberately its own screen with its own
/// folder, apart from the Claude exchange: the backup is a complete copy for the athlete only, the
/// exchange is what Claude reads. All state lives on the controller.
struct BackupScreen: View {
    @Environment(TrainingBackupController.self) private var backup
    @Environment(ClaudeExchangeController.self) private var exchange

    @State private var showFolderPicker = false
    /// The backup read from the folder and waiting for the confirmation.
    @State private var pendingRestore: TrainingBackupController.LoadedBackup?
    @State private var loadingEntry: String?
    /// Issue #1098: the row that was tapped, where the restore question appears.
    @State private var restoreEntryID: String?
    @State private var restoredAt: Date?
    /// Issue #637: asking before the missing curves are given up.
    @State private var confirmStopWaiting = false

    var body: some View {
        List {
            if !backup.isEnabled {
                Section {
                    Text("The backup is turned off in demo mode.")
                        .foregroundStyle(CapyTheme.muted)
                        .capyListRow()
                }
            }
            folderSection
            if backup.isHeldForExistingBackups {
                heldSection
            }
            statusSection
            restoreSection
            if !backup.safetyCopies.isEmpty {
                safetyCopySection
            }
        }
        .textCase(nil)
        .capyListBackground()
        .navigationTitle("Backup")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showFolderPicker) {
            FolderPicker { url in
                backup.selectFolder(url)
            }
            .ignoresSafeArea()
        }
        .onAppear {
            backup.refreshBackups()
        }
    }

    // MARK: - Sections

    private var folderSection: some View {
        Section {
            HStack(spacing: CapyTheme.space12) {
                Text("Folder")
                Spacer(minLength: 0)
                Text(verbatim: folderLabel)
                    .foregroundStyle(CapyTheme.muted)
            }
            .capyListRow()
            Button(backup.hasFolder ? LocalizedStringKey("Change folder…") : "Choose folder…") {
                showFolderPicker = true
            }
            .disabled(!backup.isEnabled)
            .capyListRow()
            if sharesClaudeFolder {
                warningRow(
                    String(localized: "This looks like the Claude exchange folder. Use a folder of its own.")
                )
            }
        } header: {
            // M3: one standing sentence, the rest behind the ⓘ (#1009).
            HStack(spacing: 0) {
                Text("Backup folder")
                CapyInfoButton(
                    "About the backup folder",
                    lines: """
                    Choose a folder of its own in iCloud Drive, e.g. iCloud Drive › Capybara-Backup, so \
                    your data survives deleting the app or a new iPhone.
                    """,
                    "Only you can read it; Claude doesn't use it."
                )
            }
        } footer: {
            Text("A complete copy of your training data, after every session and ride and when you leave the app.")
        }
    }

    private var heldSection: some View {
        Section {
            Button("Keep this iPhone's data") {
                backup.keepThisDevice()
            }
            .capyListRow()
        } header: {
            Text("Backups found")
        } footer: {
            Text(
                """
                This folder already holds backups, so automatic backups are paused. Restore one \
                below, or keep the data on this iPhone and back it up from now on.
                """
            )
        }
    }

    private var statusSection: some View {
        Section {
            HStack(spacing: CapyTheme.space12) {
                Text("Last backup")
                Spacer(minLength: 0)
                lastBackupValue
            }
            .capyListRow()
            if let error = backup.lastError {
                warningRow(error)
            }
            if backup.missingSeriesCount > 0 {
                missingSeriesRows
            }
            if let restoredAt {
                Label {
                    let date = restoredAt.formatted(date: .abbreviated, time: .shortened)
                    Text("Restored the backup from \(date).")
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(CapyTheme.success)
                }
                .font(.capyCaption)
                .capyListRow()
            }
            Button {
                backup.backUp(.manual)
            } label: {
                HStack(spacing: CapyTheme.space12) {
                    Text(backup.isWriting ? LocalizedStringKey("Backing up…") : "Back up now")
                    if backup.isWriting {
                        Spacer(minLength: 0)
                        ProgressView()
                    }
                }
            }
            .disabled(
                !backup.isEnabled || !backup.hasFolder || backup.isWriting || backup.isHeldForExistingBackups
            )
            .capyListRow()
        } header: {
            Text("Status")
        }
    }

    /// Issue #637: a restore couldn't read these curves; they come back once the files are
    /// there, or the athlete gives up on them.
    @ViewBuilder private var missingSeriesRows: some View {
        warningRow(Self.missingSeriesText(backup.missingSeriesCount))
        Button("Stop waiting for these curves", role: .destructive) {
            confirmStopWaiting = true
        }
        .capyListRow()
        .confirmationDialog(
            "Stop waiting for the missing curves?", isPresented: $confirmStopWaiting, titleVisibility: .visible
        ) {
            Button("Stop waiting", role: .destructive) {
                backup.stopWaitingForMissingSeries()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The rides keep their summary; curves that turn up later aren't put back.")
        }
    }

    private var restoreSection: some View {
        Section {
            if backup.backups.isEmpty {
                CapyEmptyState.row("No backups in this folder yet.", systemImage: "externaldrive")
                    .capyListRow()
            }
            ForEach(backup.backups) { entry in
                entryRow(entry)
            }
        } header: {
            Text("Restore")
        } footer: {
            if backup.isSessionRunning {
                Text("Finish or close the open session first.")
            } else if backup.isWriting {
                Text("A backup is being written. Restore once it's done.")
            } else {
                Text("Restoring replaces everything on this iPhone; its data is kept below first, so it can be undone.")
            }
        }
    }

    /// The copies of this iPhone's data taken before a restore — the way back from a wrong one.
    private var safetyCopySection: some View {
        Section {
            ForEach(backup.safetyCopies) { entry in
                entryRow(entry)
            }
        } header: {
            Text("Kept before a restore")
        } footer: {
            Text("The data this iPhone held just before each restore, kept on this iPhone only.")
        }
    }

    /// A backup or a kept copy; a tap reads it, then the question to replace everything asks at
    /// this row (issue #1098), where the finger is.
    private func entryRow(_ entry: TrainingBackupFiles.Entry) -> some View {
        Button {
            load(entry)
        } label: {
            HStack(spacing: CapyTheme.space12) {
                Text(verbatim: entry.date.formatted(date: .abbreviated, time: .shortened))
                Spacer(minLength: 0)
                if loadingEntry == entry.id {
                    ProgressView()
                }
            }
        }
        .disabled(!backup.canRestore || loadingEntry != nil)
        .capyListRow()
        .confirmationDialog(
            "Replace all data on this iPhone?",
            isPresented: restoreDialogBinding(for: entry),
            titleVisibility: .visible,
            presenting: pendingRestore
        ) { candidate in
            Button("Replace", role: .destructive) {
                if backup.restore(candidate) { restoredAt = candidate.backup.createdAt }
                pendingRestore = nil
            }
            Button("Cancel", role: .cancel) {
                pendingRestore = nil
            }
        } message: { candidate in
            Text(verbatim: Self.restoreMessage(
                candidate.backup.summary,
                missingSeries: candidate.missingSeriesCount, expectedSeries: candidate.expectedSeriesCount
            ))
        }
    }

    // MARK: - Actions

    private func load(_ entry: TrainingBackupFiles.Entry) {
        loadingEntry = entry.id
        restoreEntryID = entry.id
        restoredAt = nil
        Task {
            pendingRestore = await backup.loadBackup(entry)
            loadingEntry = nil
        }
    }

    /// The restore question of `entry`'s row: up once its backup is read.
    private func restoreDialogBinding(for entry: TrainingBackupFiles.Entry) -> Binding<Bool> {
        Binding(
            get: { pendingRestore != nil && restoreEntryID == entry.id },
            set: { if !$0 { pendingRestore = nil } }
        )
    }

    // MARK: - Values

    private var folderLabel: String {
        switch backup.folderState {
        case .notConfigured: String(localized: "None")
        case .configured(let name): name
        case .unavailable: String(localized: "Unavailable")
        }
    }

    /// The same folder was picked for both. Compares the full path, not the name: two folders
    /// that merely share a name are fine (issue #567).
    private var sharesClaudeFolder: Bool {
        guard let mine = backup.folderURL, let claude = exchange.folderURL else { return false }
        return FolderIdentity.isSameFolder(mine, claude)
    }

    @ViewBuilder private var lastBackupValue: some View {
        if let date = backup.lastBackupAt {
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: date.formatted(date: .abbreviated, time: .shortened))
                    Text(verbatim: date.formatted(.relative(presentation: .named)))
                        .font(.capyCaption)
                }
                .foregroundStyle(CapyTheme.muted)
            }
        } else {
            Text("Never")
                .foregroundStyle(CapyTheme.muted)
        }
    }

    private func warningRow(_ text: String) -> some View {
        Label {
            Text(verbatim: text)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(CapyTheme.cautionText)
        }
        .font(.capyCaption)
        .capyListRow()
    }

    static func restoreMessage(
        _ summary: TrainingBackup.Summary, missingSeries: Int = 0, expectedSeries: Int = 0
    ) -> String {
        let message = baseRestoreMessage(summary)
        // Issue #637: say so before the data is replaced, not afterwards.
        guard missingSeries > 0 else { return message }
        let warning = missingSeries == 1
            ? String(
                localized: """
                The curves of one imported ride aren't readable in the folder yet (iCloud may still \
                be downloading them). That ride comes back without curves until the file is there. \
                If you can, cancel and try again later.
                """
            )
            : String(
                localized: """
                The curves of \(missingSeries) of \(expectedSeries) imported rides aren't readable in \
                the folder yet (iCloud may still be downloading them). Those rides come back without \
                curves until the files are there. If you can, cancel and try again later.
                """
            )
        return message + "\n\n" + warning
    }

    static func missingSeriesText(_ count: Int) -> String {
        count == 1
            ? String(
                localized: """
                The curves of one imported ride are still missing. Capybara puts them back as soon \
                as the file is in the backup folder.
                """
            )
            : String(
                localized: """
                The curves of \(count) imported rides are still missing. Capybara puts them back as \
                soon as their files are in the backup folder.
                """
            )
    }

    private static func baseRestoreMessage(_ summary: TrainingBackup.Summary) -> String {
        let date = summary.createdAt.formatted(date: .abbreviated, time: .shortened)
        let blocks = CountText.blocks(summary.blockCount)
        let sessions = summary.completedDayCount == 1
            ? String(localized: "1 finished session")
            : String(localized: "\(summary.completedDayCount) finished sessions")
        let sets = CountText.sets(summary.loggedSetCount)
        // Issue #592: imported activities are named only when the backup has any.
        guard summary.activityCount > 0 else {
            return String(
                localized: """
                The backup from \(date) holds \(blocks), \(sessions) and \(sets). Everything on this \
                iPhone now is replaced by it.
                """
            )
        }
        let activities = summary.activityCount == 1
            ? String(localized: "1 imported activity")
            : String(localized: "\(summary.activityCount) imported activities")
        return String(
            localized: """
            The backup from \(date) holds \(blocks), \(sessions), \(sets) and \(activities). \
            Everything on this iPhone now is replaced by it.
            """
        )
    }

    /// Settings-row summary: when it last backed up, or why it doesn't.
    static func rowValue(for backup: TrainingBackupController) -> String {
        if backup.lastError != nil { return String(localized: "Problem") }
        if backup.isHeldForExistingBackups { return String(localized: "Paused") }
        switch backup.folderState {
        case .notConfigured: return String(localized: "Off")
        case .unavailable: return String(localized: "Unavailable")
        case .configured:
            guard let date = backup.lastBackupAt else { return String(localized: "Never") }
            return Calendar.current.isDateInToday(date)
                ? date.formatted(date: .omitted, time: .shortened)
                : date.formatted(date: .abbreviated, time: .omitted)
        }
    }
}
