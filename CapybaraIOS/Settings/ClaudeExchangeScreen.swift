import SwiftUI
import UIKit
import UniformTypeIdentifiers
import CapybaraTraining

/// Settings › Claude exchange (issue #441): pick the folder `ClaudeExchangeController` keeps
/// the export in (since issue #507 `capybara-context.json` + `capybara-history.json`), see when it
/// was last written and how that went (issue #497), export on demand, or hand the context file
/// straight to the share sheet (e.g. into the Claude app on iPhone).
/// Issue #442 adds the way back: import a plan Claude wrote (file picker or clipboard); a plan
/// lying in the folder is picked up whenever this screen appears. All state lives on the
/// controller; this screen only presents it — the preview itself is the app-level
/// `ClaudePlanImportSheet`.
struct ClaudeExchangeScreen: View {
    @Environment(ClaudeExchangeController.self) private var exchange
    /// Optional, as in `RideHistoryLink`: previews have no router.
    @Environment(AppRouter.self) private var router: AppRouter?

    @State private var showFolderPicker = false
    @State private var sharedFile: ExportedPDF?
    @State private var showPlanImporter = false
    /// Review 59: a plan the athlete picked or pasted here is offered on the root view, which
    /// can't show it above Settings, so its arrival closes Settings. A plan found in the folder
    /// waits until Settings closes on its own.
    @State private var closesForOffer = false

    var body: some View {
        List {
            if !exchange.isEnabled {
                Section {
                    Text("The Claude exchange is turned off in demo mode.")
                        .foregroundStyle(CapyTheme.muted)
                        .capyListRow()
                }
            }
            Section {
                HStack(spacing: CapyTheme.space12) {
                    Text("Folder")
                    Spacer(minLength: 0)
                    Text(verbatim: folderLabel)
                        .foregroundStyle(CapyTheme.muted)
                }
                .capyListRow()
                Button(folderButtonTitle) {
                    showFolderPicker = true
                }
                .disabled(!exchange.isEnabled)
                .capyListRow()
            } header: {
                // M3: one standing sentence, the rest behind the ⓘ (#1009).
                HStack(spacing: 0) {
                    Text("Files for Claude")
                    CapyInfoButton(
                        "About the exchange folder",
                        lines: """
                        Capybara writes capybara-context.json (for planning) into this folder after every \
                        change, and capybara-history.json (all data) when you leave the app.
                        """,
                        """
                        Recommended: iCloud Drive › Capybara-Claude. Claude reads the files there on the Mac; \
                        on iPhone, share the context file into the Claude app.
                        """,
                        "Claude is Anthropic's AI assistant."
                    )
                }
            } footer: {
                Text("Capybara never sends anything to Claude; you decide what Claude reads.")
            }
            Section {
                HStack(spacing: CapyTheme.space12) {
                    Text("Last export")
                    Spacer(minLength: 0)
                    lastExportValue
                }
                .capyListRow()
                exportStatusRow
                if let error = exchange.lastError {
                    Label {
                        Text(verbatim: error)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(CapyTheme.cautionText)
                    }
                    .font(.capyCaption)
                    .capyListRow()
                }
            } header: {
                HStack(spacing: 0) {
                    Text("Status")
                    CapyInfoButton(
                        "When the files arrive",
                        lines: """
                        The files are in the folder on this iPhone right away. On the Mac they appear once \
                        iCloud has synced them, usually within a minute.
                        """,
                        "Claude should read them straight from the folder, not from a copy uploaded to the project."
                    )
                }
            }
            Section {
                Button {
                    exchange.exportOnRequest()
                } label: {
                    HStack(spacing: CapyTheme.space12) {
                        Text(isExporting ? LocalizedStringKey("Exporting…") : "Export now")
                        if isExporting {
                            Spacer(minLength: 0)
                            ProgressView()
                        }
                    }
                }
                .disabled(!exchange.isEnabled || !exchange.hasFolder || exchange.isBusy)
                .capyListRow()
                Button {
                    Task {
                        if let url = await exchange.shareFileOnRequest() {
                            sharedFile = ExportedPDF(url: url)
                        }
                    }
                } label: {
                    HStack(spacing: CapyTheme.space12) {
                        Text("Share…")
                        if exchange.preparing == .share {
                            Spacer(minLength: 0)
                            ProgressView()
                        }
                    }
                }
                .disabled(!exchange.isEnabled || exchange.preparing != nil)
                .capyListRow()
            } footer: {
                Text("Share sends the context file without a folder, e.g. as an attachment in the Claude app.")
            }
            plansSection
        }
        .textCase(nil)
        .capyListBackground()
        .navigationTitle("Claude exchange")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showFolderPicker) {
            FolderPicker { url in
                exchange.selectFolder(url)
            }
            .ignoresSafeArea()
        }
        .sheet(item: $sharedFile) { file in
            ShareSheet(activityItems: [file.url])
        }
        .fileImporter(isPresented: $showPlanImporter, allowedContentTypes: [.capybaraPlan, .json]) { result in
            if case .success(let url) = result {
                closesForOffer = true
                exchange.openPlanFile(url)
            }
        }
        .onChange(of: exchange.pendingPlan?.id) { _, offered in
            guard offered != nil, closesForOffer else { return }
            closesForOffer = false
            router?.isSettingsPresented = false
        }
        .onAppear {
            // As at launch (`RootTabView`): no plan offer on top of a running training (review L5).
            if router?.workoutRoute == nil { exchange.scanForPlans() }
        }
    }

    /// Issue #442: the two manual ways a plan from Claude comes in.
    private var plansSection: some View {
        Section {
            Button("Import plan…") {
                showPlanImporter = true
            }
            .disabled(!exchange.isEnabled)
            .capyListRow()
            Button("Paste plan from clipboard") {
                closesForOffer = true
                exchange.pastePlanFromClipboard()
            }
            .disabled(!exchange.isEnabled)
            .capyListRow()
        } header: {
            HStack(spacing: 0) {
                Text("Plans from Claude")
                CapyInfoButton(
                    "Where plans come from",
                    lines: """
                    On iPhone, open a plan in Capybara from the Claude app, or copy the plan text and \
                    paste it here.
                    """,
                    "Coached athletes have their own folders under Athletes/; a plan names its athlete."
                )
            }
        } footer: {
            Text("A plan file (.capyplan) in the folder's Plans/ is offered automatically.")
        }
    }

    private var folderButtonTitle: LocalizedStringKey {
        exchange.hasFolder ? "Change folder…" : "Choose folder…"
    }

    private var folderLabel: String {
        switch exchange.folderState {
        case .notConfigured: String(localized: "None")
        case .configured(let name): name
        case .unavailable: String(localized: "Unavailable")
        }
    }

    /// Issue #497: the time with seconds plus how long ago, so a fresh export is visible even
    /// when the previous one was in the same minute.
    @ViewBuilder private var lastExportValue: some View {
        if let date = exchange.lastExportAt {
            TimelineView(.periodic(from: .now, by: 15)) { _ in
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: date.formatted(date: .abbreviated, time: .standard))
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

    /// "Export now" was tapped and its build or write is still running.
    private var isExporting: Bool {
        exchange.preparing == .export || exchange.isWriting
    }

    /// Issue #497: what the last export in this run did — running, written, failed or hung.
    @ViewBuilder private var exportStatusRow: some View {
        if exchange.preparing == .export {
            exportingRow
        } else {
            switch exchange.exportRun.status {
            case .idle:
                EmptyView()
            case .exporting:
                exportingRow
            case .succeeded(_, let summary):
                succeededRow(summary)
            case .failed(let message):
                warningRow(String(localized: "Export failed: \(message)"))
            case .timedOut:
                warningRow(
                    String(localized: "The folder didn't answer within 30 seconds. iCloud may be busy — try again.")
                )
            }
        }
    }

    private var exportingRow: some View {
        HStack(spacing: CapyTheme.space12) {
            ProgressView()
            Text("Exporting…")
                .foregroundStyle(CapyTheme.muted)
        }
        .font(.capyCaption)
        .capyListRow()
    }

    private func succeededRow(_ summary: InterchangeExportRun.Summary) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text("Exported to the folder")
                Text(verbatim: Self.sizeLine(summary))
                    .foregroundStyle(CapyTheme.muted)
            }
        } icon: {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(CapyTheme.success)
        }
        .font(.capyCaption)
        .capyListRow()
    }

    /// "Context 120 KB · History 2.1 MB", or the history's state when this run didn't write it.
    static func sizeLine(_ summary: InterchangeExportRun.Summary) -> String {
        let context = String(localized: "Context \(Self.size(summary.contextBytes))")
        let history: String
        if let bytes = summary.historyBytes {
            history = String(localized: "History \(Self.size(bytes))")
        } else if summary.historyCurrent {
            history = String(localized: "History unchanged")
        } else {
            history = String(localized: "History follows when you leave the app")
        }
        return context + " · " + history
    }

    private static func size(_ bytes: Int) -> String {
        Int64(bytes).formatted(.byteCount(style: .file))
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

    /// Settings-row summary: the folder name, or nothing while none is chosen.
    static func rowValue(for state: ClaudeExchangeController.FolderState) -> String {
        switch state {
        case .notConfigured: ""
        case .configured(let name): name
        case .unavailable: String(localized: "Unavailable")
        }
    }
}

/// The system document picker in folder mode (`UIDocumentPickerViewController` for `.folder`).
/// The picked URL is security-scoped; `ClaudeExchangeController.selectFolder` bookmarks it.
struct FolderPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void

        init(onPick: @escaping (URL) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { return }
            onPick(url)
        }
    }
}
