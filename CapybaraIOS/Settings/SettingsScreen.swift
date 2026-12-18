import SwiftUI
import SwiftData
import CapybaraTraining

/// Settings root, shown as a sheet from the gear (issue #515): one category row per topic (grey
/// row symbol, title, current value), each pushing its own sub-screen. Since issue #523 it holds
/// only preferences and devices: library, training (unit, weight step, rest sound),
/// power profile, devices, the color scheme (issue #954), Claude exchange, then Backup
/// (issue #558) on its own, the activity import (issue #592), and About.
struct SettingsScreen: View {
    @Query private var profiles: [AthleteProfile]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allClusters: [ExerciseCategory]
    @Query private var activities: [ExternalActivity]
    var prefs = WeightUnitPreference()

    @Environment(ClaudeExchangeController.self) private var exchange
    @Environment(TrainingBackupController.self) private var backup
    @Environment(SensorHub.self) private var sensors
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    #if DEBUG
    // Simulator smokes: `-openLibrary` lands directly on the exercise library.
    @State private var showLibrary = CommandLine.arguments.contains("-openLibrary")
    #else
    @State private var showLibrary = false
    #endif

    private var localProfile: AthleteProfile? {
        profiles.ownProfile
    }

    /// The library's exercise count. The 1-rep maxes moved to the Progress tab (issue #520).
    private var exerciseCount: Int {
        ExerciseLibrary.exercises(for: localProfile, allMetrics: allMetrics, allClusters: allClusters).count
    }

    var body: some View {
        let exerciseCount = self.exerciseCount
        // Issue #957: the mockup's settings list, as one row card per topic with the footnotes
        // below them, on the screen's one left edge.
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.sectionGap) {
                CapyRowGroup {
                    categoryLink(
                        icon: "books.vertical", title: "Exercise library",
                        value: String(localized: "\(exerciseCount) exercises")
                    ) { ExerciseLibraryScreen() }
                    CapyRowDivider(afterBadge: true)
                    categoryLink(
                        icon: "dumbbell", title: "Training",
                        value: TrainingSettingsScreen.weightStepLabel(prefs.stepInUnit, unit: prefs.unit)
                    ) { TrainingSettingsScreen() }
                    CapyRowDivider(afterBadge: true)
                    categoryLink(
                        icon: "bolt", title: "Power profile",
                        value: localProfile?.powerProfile?.watts(for: .threshold)
                            .map { String(localized: "FTP \($0) W") } ?? String(localized: "Not set")
                    ) { PowerProfileSettingsScreen() }
                    CapyRowDivider(afterBadge: true)
                    categoryLink(
                        icon: "dot.radiowaves.left.and.right", title: "Devices",
                        value: sensors.paired.isEmpty
                            ? String(localized: "None")
                            : String(localized: "\(sensors.paired.pairedCount) paired")
                    ) { DevicesSettingsScreen() }
                }
                // Issue #954: the color scheme, under Devices.
                CapyRowGroup {
                    categoryLink(
                        icon: "paintpalette", title: "Appearance",
                        value: themeStore.selected.displayName
                    ) { AppearanceScreen() }
                }
                // Issue #558: the Claude exchange and the backup each get a group of their own with
                // a line on what they are for, so the two folders aren't mixed up.
                footnoted("Files for planning with Claude.") {
                    categoryLink(
                        icon: "arrow.up.doc", title: "Claude exchange",
                        value: ClaudeExchangeScreen.rowValue(for: exchange.folderState)
                    ) { ClaudeExchangeScreen() }
                }
                footnoted("A private copy of all your data, to restore after deleting the app or on a new iPhone.") {
                    categoryLink(
                        icon: "externaldrive", title: "Backup",
                        value: BackupScreen.rowValue(for: backup)
                    ) { BackupScreen() }
                }
                footnoted("Rides and other activities from Strava or a bike computer.") {
                    categoryLink(
                        icon: "square.and.arrow.down", title: "Import activities",
                        value: activities.isEmpty
                            ? String(localized: "None")
                            : String(localized: "\(activities.count) imported")
                    ) { ActivityImportScreen() }
                }
                CapyRowGroup {
                    categoryLink(icon: "info.circle", title: "About", value: BuildInfo.version) {
                        VersionInfoScreen()
                    }
                }
            }
            .padding(.top, CapyTheme.space8)
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .navigationTitle("Settings")
        .navigationDestination(isPresented: $showLibrary) {
            ExerciseLibraryScreen()
        }
    }

    /// One row card with its footnote below (design language §6: the footnote starts where the
    /// row's text does).
    private func footnoted<Row: View>(
        _ footnote: LocalizedStringKey, @ViewBuilder row: () -> Row
    ) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            CapyRowGroup { row() }
            Text(footnote)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, CapyTheme.textInset)
        }
    }

    /// A settings row that pushes its sub-screen.
    private func categoryLink<Destination: View>(
        icon: String, title: LocalizedStringKey, value: String,
        @ViewBuilder destination: @escaping () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            categoryRow(icon: icon, title: title, value: value)
        }
        .buttonStyle(.plain)
    }

    /// A settings row (design language §6): the grey row symbol, the title, its value in `muted`
    /// and the chevron in `faint`.
    private func categoryRow(
        icon: String, title: LocalizedStringKey, value: String
    ) -> some View {
        HStack(spacing: CapyTheme.space12) {
            // One colour for every row (issue #707): the symbols are signposts, not categories.
            CapyIconBadge(systemImage: icon)
                .accessibilityHidden(true)
            if dynamicTypeSize.isAccessibilitySize {
                // Side by side the two break mid-word at the largest sizes.
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.ink)
                    Text(value)
                        .font(.capyRowValue)
                        .foregroundStyle(CapyTheme.muted)
                }
                Spacer(minLength: 0)
            } else {
                Text(title)
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.ink)
                Spacer(minLength: CapyTheme.space8)
                Text(value)
                    .font(.capyRowValue)
                    .foregroundStyle(CapyTheme.muted)
                    .lineLimit(1)
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CapyTheme.faint)
                .accessibilityHidden(true)
        }
        .frame(minHeight: CapyTheme.rowHeightWithSubtitle - 2 * CapyTheme.space12)
        .capyGroupRow()
    }
}
