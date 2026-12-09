import SwiftUI
import SwiftData
import UserNotifications
import CapybaraTraining

/// Training-preferences sub-screen: the athlete's preferred weight unit, the smallest weight
/// increment used by the swipe steppers in training mode (kept per-unit so switching units never
/// leaves an off-list selection), the rest timer's sound and the color
/// of the printed week sheets (issue #751). A `.time` exercise starts from its own last hold
/// (issue #523), so there is no hold setting. Each choice from a longer list is one compact row
/// (label, current value, chevron) whose tap opens an `OptionPickerSheet` half sheet (issue
/// #210) — no always-visible inline option lists; the sheet color is one row of swatches.
struct TrainingSettingsScreen: View {
    /// `UserDefaults` key for the persisted weight step (kg), shared by every screen that reads or
    /// adjusts it (training mode, 1RM entry, block/day planners) so the key and default can't
    /// drift apart — mirrors `ActiveWorkoutState.storageKey`. Predates pound support; the lb
    /// sibling key lives on `WeightUnitPreference`.
    static let weightStepStorageKey = "weightStepKg"
    static let defaultWeightStepKg = UnitSystem.kg.defaultWeightStep

    var prefs = WeightUnitPreference()

    @Query private var profiles: [AthleteProfile]
    @Environment(\.modelContext) private var modelContext
    /// Review L37: the own profile's name, "Athlete" until it is changed here.
    @State private var editingName = false
    @State private var nameError: String?
    /// Review L36: notifications refused, so a locked phone can't sound the end of a rest.
    @State private var notificationsRefused = false

    /// Labels derived from `IOSFormat.weight` so the decimal separator matches the rest of the
    /// app (locale-aware, not a hardcoded comma).
    static func weightStepLabel(_ value: Double, unit: UnitSystem) -> String {
        "\(IOSFormat.weight(value)) \(unit.unitLabel)"
    }

    /// Issue #514: the soft tone at the end of a rest or hold; the vibration always stays.
    @AppStorage(RestTimerController.soundKey) private var restSound = true

    /// Word label for a unit option — shown in the compact row and mirrored by its sheet rows.
    private static func unitLabel(_ unit: UnitSystem) -> String {
        switch unit {
        case .kg: String(localized: "Kilograms")
        case .lb: String(localized: "Pounds")
        }
    }

    /// The active unit's own stored step — kg picks write `weightStepKg`, lb picks write
    /// `weightStepLb`, so switching units never leaves the other unit's step off its own list.
    private var stepBinding: Binding<Double> {
        Binding(
            get: { prefs.stepInUnit },
            set: { newValue in
                switch prefs.unit {
                case .kg: prefs.weightStepKg = newValue
                case .lb: prefs.weightStepLb = newValue
                }
            }
        )
    }

    /// Which setting's half sheet is up — `nil` when none is.
    @State private var activePicker: ActivePicker?

    private enum ActivePicker: Identifiable {
        case unit
        case weightStep

        var id: Self { self }
    }

    var body: some View {
        List {
            if let profile = profiles.ownProfile {
                Section {
                    settingRow(title: "Name", value: profile.name) {
                        editingName = true
                    }
                } footer: {
                    Text(nameError ?? String(
                        localized: "Shown in Progress beside coached athletes and in the Claude exchange."
                    ))
                }
            }
            Section {
                settingRow(title: "Unit", value: Self.unitLabel(prefs.unit)) {
                    activePicker = .unit
                }
            } footer: {
                Text("Weights throughout the app display and are entered in this unit.")
            }
            Section {
                settingRow(
                    title: "Weight step",
                    value: Self.weightStepLabel(prefs.stepInUnit, unit: prefs.unit)
                ) {
                    activePicker = .weightStep
                }
            } footer: {
                Text("Smallest increment when adjusting a weight by swipe or arrows, in training and 1-rep-max entry.")
            }
            Section {
                Toggle("Sound at the end", isOn: $restSound)
                    .tint(CapyTheme.accent)
                    .capyListRow()
            } header: {
                Text("Rest timer")
            } footer: {
                VStack(alignment: .leading, spacing: CapyTheme.space8) {
                    Text(
                        """
                        A rest starts after every logged set: your last rest for that exercise, \
                        otherwise 3 minutes after a main lift and 90 seconds after everything else. \
                        Its end, and the end of a hold, vibrates and plays a soft tone.
                        """
                    )
                    if notificationsRefused {
                        Text(
                            """
                            Notifications are off for Capybara, so the end of a rest can't sound \
                            while the phone is locked. You can turn them on in the Settings app.
                            """
                        )
                    }
                }
            }
            // Issue #751: the own profile's sheet color; a coached athlete's is on their page.
            if let profile = profiles.ownProfile {
                Section {
                    ExportAccentPicker(profile: profile)
                        .capyListRow()
                } header: {
                    Text("PDF export")
                } footer: {
                    Text("The accent color of your printed week sheets.")
                }
            }
        }
        .capyListBackground()
        .task {
            notificationsRefused = await UNUserNotificationCenter.current().notificationSettings()
                .authorizationStatus == .denied
        }
        .navigationTitle("Training")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $activePicker) { picker in
            pickerSheet(for: picker)
        }
        .sheet(isPresented: $editingName) {
            AthleteNameSheet(
                title: String(localized: "Your name"), initialName: profiles.ownProfile?.name ?? ""
            ) { name in
                rename(to: name)
            }
        }
    }

    private func rename(to name: String) {
        guard let profile = profiles.ownProfile else { return }
        do {
            try AthleteRoster.rename(profile, to: name, context: modelContext)
            nameError = nil
        } catch {
            nameError = error.localizedDescription
        }
    }

    /// Compact Apple-Settings-style row: label left, current value + chevron right — the chevron
    /// styled as in `OptionPickerSheet` rows. Tapping opens the setting's half sheet.
    private func settingRow(
        title: LocalizedStringKey, value: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: CapyTheme.space12) {
                Text(title)
                Spacer(minLength: 0)
                Text(verbatim: value)
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .capyListRow()
    }

    /// One generic `OptionPickerSheet` serves every setting: unit via `prefs.unit`, weight step
    /// through `stepBinding`'s per-unit routing.
    @ViewBuilder
    private func pickerSheet(for picker: ActivePicker) -> some View {
        switch picker {
        case .unit:
            OptionPickerSheet(
                title: "Unit",
                options: UnitSystem.allCases.map { .init(value: $0, label: Self.unitLabel($0)) },
                selection: prefs.unit,
                onSelect: { prefs.unit = $0 }
            )
        case .weightStep:
            OptionPickerSheet(
                title: "Weight step",
                options: prefs.unit.weightStepOptions.map {
                    .init(value: $0, label: Self.weightStepLabel($0, unit: prefs.unit))
                },
                selection: prefs.stepInUnit,
                onSelect: { stepBinding.wrappedValue = $0 }
            )
        }
    }
}
