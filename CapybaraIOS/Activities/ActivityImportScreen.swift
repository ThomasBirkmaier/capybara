import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import CapybaraTraining

/// Settings › Import activities (issue #592): bring in rides recorded outside the app — the
/// unpacked Strava archive (a folder) or single FIT, GPX and TCX files — after a preview of what
/// would be added. Also shown as a sheet when another app hands a file over. The imported rides
/// then appear in the Ride tab's lists; other sports are listed here.
struct ActivityImportScreen: View {
    @Environment(ActivityImportController.self) private var importer
    @Query(sort: \ExternalActivity.startDate, order: .reverse) private var activities: [ExternalActivity]

    /// What the file picker picks; kept after it closes, so its result is read the right way.
    @State private var pickerKind = PickerKind.folder
    @State private var showsPicker = false
    @State private var showsFailures = false
    @AppStorage(PairedBikeComputer.storageKey) private var bikeComputerJSON = ""

    private var bikeComputer: PairedBikeComputer? { PairedBikeComputer.decode(bikeComputerJSON) }

    private enum PickerKind {
        case folder, files
    }

    private var rideCount: Int { activities.filter(\.sport.isCycling).count }
    private var otherActivities: [ExternalActivity] { activities.filter { !$0.sport.isCycling } }

    var body: some View {
        List {
            phaseSection
            if !importer.isBusy, !isPreviewing {
                chooseSection
            }
            importedSection
        }
        .textCase(nil)
        .capyListBackground()
        .navigationTitle("Import activities")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showsPicker,
            allowedContentTypes: pickerKind == .files ? [.item] : [.folder],
            allowsMultipleSelection: pickerKind == .files
        ) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            if pickerKind == .files {
                importer.read(files: urls)
            } else if let folder = urls.first {
                importer.read(folder: folder)
            }
        }
    }

    private func pick(_ kind: PickerKind) {
        pickerKind = kind
        showsPicker = true
    }

    private var isPreviewing: Bool {
        if case .preview = importer.phase { return true }
        return false
    }

    // MARK: - Sections

    private var chooseSection: some View {
        Section {
            // Issue #799: the paired Garmin Edge, over Bluetooth.
            if let bikeComputer {
                Button("Load from \(bikeComputer.name)") { importer.loadFromEdge(bikeComputer) }
                    .capyListRow()
            }
            Button("Choose folder…") { pick(.folder) }
                .capyListRow()
            Button("Choose files…") { pick(.files) }
                .capyListRow()
        } header: {
            Text("Import")
        } footer: {
            Text(
                """
                From Strava: on strava.com, open Settings › My Account › Download or Delete Your \
                Account and request your archive. Unzip it in the Files app with a tap, then choose \
                its folder here. Single FIT, GPX or TCX files from a bike computer work too, and a \
                Garmin Edge paired in Settings › Devices hands over its rides by itself. Rides \
                already in Capybara are skipped; importing them again only adds a left/right balance, \
                a name or a description they didn't have yet. The files themselves stay where they are.
                """
            )
        }
    }

    @ViewBuilder
    private var phaseSection: some View {
        switch importer.phase {
        case .idle:
            EmptyView()
        case .reading(let done, let total):
            Section {
                VStack(alignment: .leading, spacing: CapyTheme.space8) {
                    if total > 0 {
                        ProgressView(value: Double(done), total: Double(total))
                        Text("Reading \(done) of \(total) files…")
                            .font(.capyCaption)
                            .foregroundStyle(CapyTheme.muted)
                    } else {
                        ProgressView()
                        Text("Looking for activity files…")
                            .font(.capyCaption)
                            .foregroundStyle(CapyTheme.muted)
                    }
                }
                .capyListRow()
                Button("Cancel", role: .cancel) { importer.reset() }
                    .capyListRow()
            }
        case .edge(let step):
            edgeSection(step)
        case .preview(let preview):
            previewSection(preview)
        case .finished(let count, let balanced, let named):
            Section {
                // A second import that only filled in imported nothing new: no "0 activities".
                if count > 0 || (balanced == 0 && named == 0) {
                    Label(String(localized: "\(count) activities imported."), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(CapyTheme.success)
                        .capyListRow()
                }
                if balanced > 0 {
                    Label(
                        String(localized: "\(balanced) rides got their left/right balance."),
                        systemImage: "checkmark.circle.fill"
                    )
                    .foregroundStyle(CapyTheme.success)
                    .capyListRow()
                }
                if named > 0 {
                    Label(
                        String(localized: "\(named) activities got their name from Strava."),
                        systemImage: "checkmark.circle.fill"
                    )
                    .foregroundStyle(CapyTheme.success)
                    .capyListRow()
                }
                Button("Done") { importer.reset() }
                    .capyListRow()
            }
        case .failed(let message):
            Section {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(CapyTheme.cautionText)
                    .capyListRow()
                Button("OK") { importer.reset() }
                    .capyListRow()
            }
        }
    }

    /// Issue #799, SR-6d78e9: which step of the import from the Edge runs, and how far it is.
    private func edgeSection(_ step: GarminEdgeImporter.Progress) -> some View {
        Section {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                switch step {
                case .connecting:
                    ProgressView()
                    Text("Connecting to the Edge…")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                case .searching(let read, let total):
                    ProgressView(value: Double(read), total: Double(max(total, 1)))
                    Text("Looking for rides: \(read) of \(total) file slots…")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                case .loading(let file, let total, let share):
                    ProgressView(value: share)
                    Text("Loading ride \(file) of \(total): \(Int((share * 100).rounded())) %")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
            .capyListRow()
            Button("Cancel", role: .cancel) { importer.reset() }
                .capyListRow()
        } footer: {
            Text("Keep the Edge switched on and close to the phone. You can leave the app meanwhile.")
        }
    }

    private func previewSection(_ preview: ActivityImportPreview) -> some View {
        Section {
            ForEach(preview.countsBySport, id: \.sport) { entry in
                valueRow(entry.sport.label, value: "\(entry.count)")
                    .capyListRow()
            }
            if let first = preview.firstStart, let last = preview.lastStart {
                valueRow(
                    String(localized: "Period"),
                    value: "\(first.formatted(date: .abbreviated, time: .omitted)) – "
                        + last.formatted(date: .abbreviated, time: .omitted)
                )
                .capyListRow()
            }
            if preview.duplicateCount > 0 {
                valueRow(String(localized: "Already in Capybara"), value: "\(preview.duplicateCount)")
                    .capyListRow()
            }
            refreshRows(preview)
            if preview.withoutFileCount > 0 {
                valueRow(String(localized: "Entered by hand on Strava, no file"), value: "\(preview.withoutFileCount)")
                    .capyListRow()
            }
            if !preview.failures.isEmpty {
                failuresGroup(preview.failures)
                    .capyListRow()
            }
            Button(importTitle(preview)) { importer.confirm() }
                .disabled(!preview.hasChanges)
                .capyListRow()
            Button("Cancel", role: .cancel) { importer.reset() }
                .capyListRow()
        } header: {
            Text("Found")
        } footer: {
            Text("Nothing is saved before you tap Import.")
        }
    }

    /// Rows for already imported activities that this import completes (balance, names),
    /// and the hint when the archive index is missing.
    @ViewBuilder
    private func refreshRows(_ preview: ActivityImportPreview) -> some View {
        // Issue #593: rides imported before the balance was read get it now.
        if preview.balanceRefreshCount > 0 {
            valueRow(
                String(localized: "Of these, get left/right balance"), value: "\(preview.balanceRefreshCount)"
            )
            .capyListRow()
        }
        // Issue #622: activities imported without Strava's activities.csv get their names now.
        if preview.nameRefreshCount > 0 {
            valueRow(String(localized: "Of these, get their name"), value: "\(preview.nameRefreshCount)")
                .capyListRow()
        }
        if preview.lacksArchiveIndex {
            Label(
                String(
                    localized: """
                    No activities.csv found, so names and descriptions are missing. For a Strava \
                    archive, choose its main folder, the one that holds activities.csv.
                    """
                ),
                systemImage: "info.circle"
            )
            .font(.capyCaption)
            .foregroundStyle(CapyTheme.muted)
            .capyListRow()
        }
    }

    private func failuresGroup(_ failures: [ActivityImportFailure]) -> some View {
        DisclosureGroup(isExpanded: $showsFailures) {
            ForEach(failures, id: \.fileName) { failure in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: failure.fileName)
                        .font(.capyCaption.weight(.semibold))
                    Text(verbatim: failure.reason)
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
        } label: {
            valueRow(String(localized: "Couldn't be read"), value: "\(failures.count)")
        }
    }

    private func importTitle(_ preview: ActivityImportPreview) -> String {
        guard preview.toImport.isEmpty, !preview.toRefresh.isEmpty else {
            return String(localized: "Import \(preview.toImport.count) activities")
        }
        return preview.nameRefreshCount == 0
            ? String(localized: "Add left/right balance to \(preview.balanceRefreshCount) rides")
            : String(localized: "Update \(preview.toRefresh.count) activities")
    }

    private var importedSection: some View {
        Section {
            valueRow(String(localized: "Rides"), value: "\(rideCount)")
                .capyListRow()
            if !otherActivities.isEmpty {
                NavigationLink {
                    OtherActivitiesScreen()
                } label: {
                    valueRow(String(localized: "Other activities"), value: "\(otherActivities.count)")
                }
                .capyListRow()
            }
        } header: {
            Text("Imported")
        } footer: {
            Text("Imported rides are listed in the Ride tab under Recent rides and All.")
        }
    }

    private func valueRow(_ title: String, value: String) -> some View {
        HStack(spacing: CapyTheme.space12) {
            Text(verbatim: title)
            Spacer(minLength: 0)
            Text(verbatim: value)
                .foregroundStyle(CapyTheme.muted)
                .monospacedDigit()
        }
    }
}

/// The imported activities that aren't rides (issue #592): kept with their summary only. Its own
/// query, so a deleted one leaves the list at once.
struct OtherActivitiesScreen: View {
    @Query(sort: \ExternalActivity.startDate, order: .reverse) private var all: [ExternalActivity]

    private var activities: [ExternalActivity] { all.filter { !$0.sport.isCycling } }

    var body: some View {
        List(activities) { activity in
            NavigationLink {
                ImportedActivityScreen(activityID: activity.id)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: activity.displayName)
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.ink)
                    Text(verbatim: ActivityFormat.caption(activity))
                        .font(.capyRowSubtitle)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
            .capyListRow()
        }
        .textCase(nil)
        .capyListBackground()
        .navigationTitle("Other activities")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The import as a sheet, for a file another app handed over (issue #592).
struct ActivityImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ActivityImportController.self) private var importer

    var body: some View {
        NavigationStack {
            ActivityImportScreen()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            importer.reset()
                            dismiss()
                        }
                    }
                }
        }
    }
}
