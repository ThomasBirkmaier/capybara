import SwiftUI
import CapybaraTraining

/// Settings root, shown as a sheet from the gear (issue #515): one category row per topic (grey
/// row symbol, title, current value), each pushing its own sub-screen. Since issue #523 it holds
/// only preferences and devices, in two cards: training (unit, weight step, rest sound), devices
/// and the color scheme (issue #954); then Claude exchange, Backup (issue #558) and About.
/// The power profile lives on Progress › Bike only (issue #1021), the activity import in
/// Ride › All rides (issue #1022), the exercise library in Progress › Exercises (issue #1026).
struct SettingsScreen: View {
    var prefs = WeightUnitPreference()

    @Environment(ClaudeExchangeController.self) private var exchange
    @Environment(TrainingBackupController.self) private var backup
    @Environment(SensorHub.self) private var sensors
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Issue #957: the mockup's settings list on the screen's one left edge; two cards, no
        // standing sentences (design language §6).
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.sectionGap) {
                CapyRowGroup {
                    // Issue #1098: the value says what the number is.
                    categoryLink(
                        icon: "dumbbell", title: "Training",
                        value: trainingValue
                    ) { TrainingSettingsScreen() }
                    CapyRowDivider(afterBadge: true)
                    categoryLink(
                        icon: "dot.radiowaves.left.and.right", title: "Devices",
                        value: sensors.paired.isEmpty
                            ? String(localized: "None")
                            : String(localized: "\(sensors.paired.pairedCount) paired")
                    ) { DevicesSettingsScreen() }
                    CapyRowDivider(afterBadge: true)
                    // Issue #954: the color scheme, under Devices.
                    categoryLink(
                        icon: "paintpalette", title: "Appearance",
                        value: themeStore.selected.displayName
                    ) { AppearanceScreen() }
                }
                // The two folders, Claude exchange and Backup (issue #558; each sub-screen says what
                // its folder is for), and About.
                CapyRowGroup {
                    categoryLink(
                        icon: "arrow.up.doc", title: "Claude exchange",
                        value: ClaudeExchangeScreen.rowValue(for: exchange.folderState)
                    ) { ClaudeExchangeScreen() }
                    CapyRowDivider(afterBadge: true)
                    categoryLink(
                        icon: "externaldrive", title: "Backup",
                        value: BackupScreen.rowValue(for: backup)
                    ) { BackupScreen() }
                    CapyRowDivider(afterBadge: true)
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
    }

    /// "Weight step 2.5 kg": the Training row's value names what the number is (issue #1098).
    private var trainingValue: String {
        let step = TrainingSettingsScreen.weightStepLabel(prefs.stepInUnit, unit: prefs.unit)
        return String(localized: "Weight step \(step)")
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
        .buttonStyle(.capyPress)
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
            CapyRowChevron()
        }
        .frame(minHeight: CapyTheme.rowHeightWithSubtitle - 2 * CapyTheme.space12)
        .capyGroupRow()
    }
}
