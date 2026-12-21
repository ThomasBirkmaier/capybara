import SwiftUI
import SwiftData
import CapybaraTraining

/// The power profile (issue #462): the four reference values from a power test, the optional
/// maximum and lactate threshold heart rates (LTHR, issue #631) and the test date. Interval targets
/// are written relative to these values and resolved to watts before each ride. Its one home is
/// Progress › Bike (issue #1021), which opens it as a sheet (`ProgressPowerProfileSection`).
///
/// Save sits top right and stays disabled until all four values are valid. A small "How it works"
/// box shows what the typed values mean for a few typical intervals. Saving records the values in
/// the profile's history from the test date (issue #631); changing a value moves the test date to
/// today, so a new value doesn't overwrite an old test by accident. "History" lists and adds
/// earlier values. "From your rides" shows the running FTP estimate (issue #712).
struct PowerProfileScreen: View {
    @Query private var profiles: [AthleteProfile]
    @Query private var days: [TrainingDay]
    @Query private var activities: [ExternalActivity]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var wattsText: [PowerProfile.Reference: String] = [:]
    @State private var maxHeartRateText = ""
    @State private var thresholdHeartRateText = ""
    @State private var testedAt = Date()
    @State private var didPrefill = false
    /// Issue #712: what the rides show of the FTP with the saved profile, worked out when the
    /// screen comes up.
    @State private var estimate: ThresholdEstimate.Standing?
    @FocusState private var focusedField: Bool

    private var profile: AthleteProfile? { profiles.ownProfile }

    var body: some View {
        Form {
            Section {
                ForEach(PowerProfile.Reference.allCases, id: \.self) { reference in
                    valueRow(reference)
                }
            } header: {
                Text("Power profile")
            } footer: {
                Text("Enter the values from a power test, for example from your training app.")
            }

            Section {
                heartRateRow(
                    "Maximum heart rate", explanation: "Optional · heart-rate zones without an LTHR",
                    text: $maxHeartRateText
                )
                heartRateRow(
                    "Lactate threshold heart rate (LTHR)", explanation: "Optional · heart-rate zones from it",
                    text: $thresholdHeartRateText
                )
                DatePicker("Test date", selection: $testedAt, in: ...Date(), displayedComponents: .date)
            } footer: {
                Text("Saved values apply from the test date. Rides before it keep the values of their time.")
            }

            if let table = TrainingZones.heartRateZoneTable(profile: heartRateProfile) {
                Section {
                    ForEach(table.rows, id: \.zone.number) { row in
                        heartRateZoneRow(row, table: table)
                    }
                } header: {
                    Text("Heart-rate zones")
                } footer: {
                    Text(RideZoneStyle.heartRateBasisText(table))
                }
            }

            if let estimate {
                PowerProfileEstimateSection(
                    standing: estimate, typedThreshold: typedValues.thresholdWatts,
                    onUse: { wattsText[.threshold] = String($0) }
                )
            }

            Section {
                NavigationLink {
                    PowerProfileHistoryScreen()
                } label: {
                    Text("History")
                }
            } footer: {
                Text("Your values over time, and values you knew earlier.")
            }

            if let draft = draftProfile {
                Section {
                    examples(draft)
                } header: {
                    Text("How it works")
                }
            }
        }
        .textCase(nil)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(CapyTheme.background)
        .navigationTitle("Power profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save)
                    .disabled(draftProfile == nil)
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focusedField = false }
            }
        }
        .onAppear(perform: prefill)
    }

    // MARK: - Rows

    private func valueRow(_ reference: PowerProfile.Reference) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(reference.title)
                Text(reference.explanation)
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
            Spacer(minLength: CapyTheme.space8)
            numberField(text: Binding(
                get: { wattsText[reference] ?? "" },
                set: { wattsText[reference] = $0 }
            ))
            Text(TargetCorridor.Metric.power.unit)
                .foregroundStyle(CapyTheme.muted)
        }
        .accessibilityElement(children: .combine)
    }

    private func heartRateRow(
        _ title: LocalizedStringKey, explanation: LocalizedStringKey, text: Binding<String>
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(explanation)
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
            Spacer(minLength: CapyTheme.space8)
            numberField(text: text)
            Text(TargetCorridor.Metric.heartRate.unit)
                .foregroundStyle(CapyTheme.muted)
        }
        .accessibilityElement(children: .combine)
    }

    /// Issue #847: one heart-rate zone with its colour, name, share of the value it comes from
    /// and its bpm, e.g. "Z2 · Endurance · from 69 % LTHR · 113–136 bpm".
    private func heartRateZoneRow(
        _ row: HeartRateZoneRow, table: TrainingZones.HeartRateZoneTable
    ) -> some View {
        let reference = table.basis == .threshold ? "LTHR" : "HRmax"
        let share: String
        let bpm: String
        if row.zone.number == 1, let upper = row.upperPercent, let last = row.lastBPM {
            share = String(localized: "below \(upper) % \(reference)")
            bpm = String(localized: "up to \(last) bpm")
        } else if let last = row.lastBPM {
            share = String(localized: "from \(row.lowerPercent) % \(reference)")
            bpm = String(localized: "\(row.firstBPM)–\(last) bpm")
        } else {
            share = String(localized: "from \(row.lowerPercent) % \(reference)")
            bpm = String(localized: "from \(row.firstBPM) bpm")
        }
        return HStack(spacing: CapyTheme.space12) {
            Circle()
                .fill(RideZoneStyle.color(row.zone.number))
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: RideZoneStyle.chipText(row.zone))
                Text(verbatim: share)
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
            Spacer(minLength: CapyTheme.space8)
            ValueUnitText(formatted: bpm, size: .rowValue)
        }
        .accessibilityElement(children: .combine)
    }

    private func numberField(text: Binding<String>) -> some View {
        TextField(String(localized: "–"), text: text)
            .keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
            .font(.capyNum)
            .frame(maxWidth: 72)
            .focused($focusedField)
            .onChange(of: text.wrappedValue) { valueEdited() }
    }

    /// Issue #631: a value typed differently from the saved one is a new test, from today, unless
    /// the date was already moved by hand.
    private func valueEdited() {
        guard let stored = profile?.powerProfile, let tested = stored.testedAt,
              Calendar.current.isDate(testedAt, inSameDayAs: tested),
              typedValues != stored.valuesOnly else { return }
        testedAt = Date()
    }

    /// Whatever the fields hold, invalid ones as missing.
    private var typedValues: PowerProfile {
        var typed = PowerProfile()
        for reference in PowerProfile.Reference.allCases {
            typed.setWatts(Int((wattsText[reference] ?? "").trimmingCharacters(in: .whitespaces)), for: reference)
        }
        typed.maxHeartRate = Int(maxHeartRateText.trimmingCharacters(in: .whitespaces))
        typed.thresholdHeartRate = Int(thresholdHeartRateText.trimmingCharacters(in: .whitespaces))
        return typed
    }

    /// Issue #847: the heart rates as typed, valid ones only, for the zone list; it follows the
    /// fields before Save.
    private var heartRateProfile: PowerProfile {
        TrainingZones.typedHeartRates(maximum: maxHeartRateText, threshold: thresholdHeartRateText)
    }

    /// A typical interval shown in "How it works".
    private struct Example: Identifiable {
        let name: String
        let target: RelativePowerTarget
        var id: String { name }
    }

    private static let exampleIntervals = [
        Example(name: String(localized: "Threshold 3 × 8"), target: RelativePowerTarget(.threshold, 95, 100)),
        Example(name: String(localized: "VO2max 5 × 3"), target: RelativePowerTarget(.map, 95, 100)),
        Example(name: String(localized: "Endurance"), target: RelativePowerTarget(.threshold, 65, 72))
    ]

    /// Three typical intervals resolved with the typed values.
    private func examples(_ draft: PowerProfile) -> some View {
        ForEach(Self.exampleIntervals) { example in
            if let range = draft.resolve(example.target) {
                let target = example.target
                HStack {
                    Text(verbatim: "\(example.name) · \(Int(target.lowerPercent))–\(Int(target.upperPercent)) % "
                        + target.reference.abbreviation)
                        .font(.capyCaption)
                    Spacer(minLength: CapyTheme.space8)
                    Text(verbatim: "\(Int(range.lower))–\(Int(range.upper)) W")
                        .font(.capyNum)
                }
            }
        }
    }

    // MARK: - State

    private func parsed(_ text: String, in range: ClosedRange<Int>) -> Int? {
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)), range.contains(value) else { return nil }
        return value
    }

    /// The profile as typed; nil while a required value is missing or out of range, or the
    /// optional maximum heart rate holds something invalid.
    private var draftProfile: PowerProfile? {
        var draft = PowerProfile(testedAt: testedAt)
        for reference in PowerProfile.Reference.allCases {
            guard let watts = parsed(wattsText[reference] ?? "", in: PowerProfile.wattsRange) else { return nil }
            draft.setWatts(watts, for: reference)
        }
        let heartRate = maxHeartRateText.trimmingCharacters(in: .whitespaces)
        if !heartRate.isEmpty {
            guard let value = parsed(heartRate, in: PowerProfile.maxHeartRateRange) else { return nil }
            draft.maxHeartRate = value
        }
        let threshold = thresholdHeartRateText.trimmingCharacters(in: .whitespaces)
        if !threshold.isEmpty {
            guard let value = parsed(threshold, in: PowerProfile.thresholdHeartRateRange) else { return nil }
            draft.thresholdHeartRate = value
        }
        return draft
    }

    private func prefill() {
        // Every time the screen comes up: History may have changed what the estimate rests on.
        estimate = ThresholdEstimate.standing(
            profile: profile, days: days, activities: activities, withSeries: false
        )
        guard !didPrefill else { return }
        didPrefill = true
        guard let stored = profile?.powerProfile else { return }
        for reference in PowerProfile.Reference.allCases {
            wattsText[reference] = stored.watts(for: reference).map(String.init) ?? ""
        }
        maxHeartRateText = stored.maxHeartRate.map(String.init) ?? ""
        thresholdHeartRateText = stored.thresholdHeartRate.map(String.init) ?? ""
        testedAt = stored.testedAt ?? Date()
    }

    private func save() {
        guard let draft = draftProfile, let profile else { return }
        profile.savePowerProfile(draft)
        modelContext.saveChanges()
        dismiss()
    }
}
