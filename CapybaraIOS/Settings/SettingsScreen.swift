import SwiftUI
import SwiftData
import CapybaraTraining

/// Settings root, shown as a sheet from the gear (issue #515): one category row per topic (round
/// icon badge, title, current value), each pushing its own sub-screen. Since issue #523 it holds
/// only preferences and devices: library, training (unit, weight step, rest sound, travel time),
/// power profile, devices, Claude exchange, then Backup (issue #558) on its own, the activity
/// import (issue #592), and About.
struct SettingsScreen: View {
    @Query private var profiles: [AthleteProfile]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allClusters: [ExerciseCategory]
    @Query private var activities: [ExternalActivity]
    var prefs = WeightUnitPreference()

    @Environment(ClaudeExchangeController.self) private var exchange
    @Environment(TrainingBackupController.self) private var backup
    @Environment(SensorHub.self) private var sensors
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
        List {
            Section {
                NavigationLink {
                    ExerciseLibraryScreen()
                } label: {
                    categoryRow(
                        icon: "books.vertical.fill",
                        title: "Exercise library",
                        value: String(localized: "\(exerciseCount) exercises")
                    )
                }
                .capyListRow()
                NavigationLink {
                    TrainingSettingsScreen()
                } label: {
                    categoryRow(
                        icon: "dumbbell.fill",
                        title: "Training",
                        value: TrainingSettingsScreen.weightStepLabel(prefs.stepInUnit, unit: prefs.unit)
                    )
                }
                .capyListRow()
                NavigationLink {
                    PowerProfileSettingsScreen()
                } label: {
                    categoryRow(
                        icon: "bolt.fill",
                        title: "Power profile",
                        value: localProfile?.powerProfile?.watts(for: .threshold)
                            .map { String(localized: "FTP \($0) W") } ?? String(localized: "Not set")
                    )
                }
                .capyListRow()
                NavigationLink {
                    DevicesSettingsScreen()
                } label: {
                    categoryRow(
                        icon: "dot.radiowaves.left.and.right",
                        title: "Devices",
                        value: sensors.paired.isEmpty
                            ? String(localized: "None")
                            : String(localized: "\(sensors.paired.devices.count) paired")
                    )
                }
                .capyListRow()
            }
            // Issue #558: the Claude exchange and the backup each get a section of their own with a
            // line on what they are for, so the two folders aren't mixed up.
            Section {
                NavigationLink {
                    ClaudeExchangeScreen()
                } label: {
                    categoryRow(
                        icon: "arrow.up.doc.fill",
                        title: "Claude exchange",
                        value: ClaudeExchangeScreen.rowValue(for: exchange.folderState)
                    )
                }
                .capyListRow()
            } footer: {
                Text("Files for planning with Claude.")
            }
            Section {
                NavigationLink {
                    BackupScreen()
                } label: {
                    categoryRow(
                        icon: "externaldrive.fill",
                        title: "Backup",
                        value: BackupScreen.rowValue(for: backup)
                    )
                }
                .capyListRow()
            } footer: {
                Text("A private copy of all your data, to restore after deleting the app or on a new iPhone.")
            }
            Section {
                NavigationLink {
                    ActivityImportScreen()
                } label: {
                    categoryRow(
                        icon: "square.and.arrow.down.fill",
                        title: "Import activities",
                        value: activities.isEmpty
                            ? String(localized: "None")
                            : String(localized: "\(activities.count) imported")
                    )
                }
                .capyListRow()
            } footer: {
                Text("Rides and other activities from Strava or a bike computer.")
            }
            Section {
                NavigationLink {
                    VersionInfoScreen()
                } label: {
                    categoryRow(
                        icon: "info.circle.fill",
                        title: "About",
                        value: BuildInfo.version
                    )
                }
                .capyListRow()
            }
        }
        .capyListBackground()
        .navigationTitle("Settings")
        .navigationDestination(isPresented: $showLibrary) {
            ExerciseLibraryScreen()
        }
    }

    private func categoryRow(
        icon: String, title: LocalizedStringKey, value: String
    ) -> some View {
        HStack(spacing: 12) {
            // One colour for every row (issue #707): the badges are signposts, not categories.
            CapyIconBadge(systemImage: icon)
            if dynamicTypeSize.isAccessibilitySize {
                // Side by side the two break mid-word at the largest sizes.
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(value)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(title)
                Spacer()
                Text(value)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
