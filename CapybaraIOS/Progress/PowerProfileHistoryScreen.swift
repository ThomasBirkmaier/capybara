import SwiftUI
import SwiftData
import CapybaraTraining

/// The power profile's History (issue #631), behind the power profile on Progress › Bike: its
/// entries, like a 1RM's history. Each entry applies from its date until a later one changes a
/// value; a ride is evaluated with the values of its day. "Add" enters values known from an earlier
/// day (an old FTP test, say); adding on a day that has an entry merges into it. An entry is deleted
/// from its long-press menu (issue #1034: one card like Ride › All rides, no list to swipe in).
/// Before the first entry the app estimates FTP, LTHR and the maximum heart rate from the rides of
/// the time. The charts over time stand on Progress › Bike only (`PowerProfileHistoryCharts`,
/// issue #1021), right above the way in here.
struct PowerProfileHistoryScreen: View {
    @Query private var profiles: [AthleteProfile]
    @Environment(\.modelContext) private var modelContext

    @State private var showsAdd = false
    @State private var pendingDeletion: PowerProfileHistory.Entry?

    private var profile: AthleteProfile? { profiles.ownProfile }

    private var history: PowerProfileHistory { profile?.powerProfileHistory ?? PowerProfileHistory() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
                if history.entries.isEmpty {
                    CapyEmptyState.row(
                        "Save your power profile, or add values you knew earlier.", systemImage: "bolt", framed: true
                    )
                } else {
                    CapyRowGroup {
                        ForEach(Array(history.entries.reversed().enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { CapyRowDivider() }
                            row(entry)
                                .capyGroupRow()
                                .contextMenu {
                                    Button(role: .destructive) {
                                        pendingDeletion = entry
                                    } label: {
                                        Label("Delete entry", systemImage: "trash")
                                    }
                                }
                                .accessibilityActions {
                                    Button(String(localized: "Delete entry")) { pendingDeletion = entry }
                                }
                        }
                    }
                }
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.top, CapyTheme.space16)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // #1009: the rules behind an ⓘ instead of six lines under the list.
            ToolbarItem(placement: .topBarTrailing) {
                CapyInfoButton(
                    "How the values are dated",
                    lines: "Each entry applies from its date until a later one changes a value.",
                    "Before the first entry, rides use values estimated from the rides of that time.",
                    "FTP: best 20 min of the two years before, older rides fading slowly.",
                    "LTHR: highest 20-min heart rate of a hard ride in five years, older ones fading.",
                    "Max HR: highest of the five years before, older ones fading.",
                    "Estimated values are marked on the ride."
                )
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showsAdd = true
                } label: {
                    Label("Add earlier values", systemImage: "plus")
                }
                .disabled(profile == nil)
            }
        }
        .sheet(isPresented: $showsAdd) {
            NavigationStack {
                PowerProfileEntrySheet(latestDay: latestEarlierDay) { values, day in
                    profile?.addEarlierPowerProfileValues(values, on: day)
                    modelContext.saveChanges()
                }
            }
        }
        .confirmationDialog(
            "Delete this entry?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { entry in
            Button("Delete entry", role: .destructive) {
                CapyHaptics.play(.deleteConfirmed)
                profile?.removePowerProfileEntry(entry.id)
                modelContext.saveChanges()
            }
        } message: { _ in
            Text("Rides from its date on are evaluated with the entry before it, or with estimated values.")
        }
    }

    /// Earlier values end the day before today's profile's test day (else yesterday): from then on
    /// today's profile applies.
    private var latestEarlierDay: Date {
        let calendar = Calendar.current
        let limit = calendar.startOfDay(for: profile?.powerProfile?.testedAt ?? Date())
        return calendar.date(byAdding: .day, value: -1, to: limit) ?? limit
    }

    private func row(_ entry: PowerProfileHistory.Entry) -> some View {
        let changes = history.changes(in: entry)
        let shown: [(PowerProfile.Value, Int)] = changes.isEmpty
            ? PowerProfile.Value.allCases.compactMap { value in entry.values.value(value).map { (value, $0) } }
            : changes.map { ($0.value, $0.amount) }
        return HStack(alignment: .firstTextBaseline) {
            Text(entry.validFrom.formatted(date: .abbreviated, time: .omitted))
                .font(.capyRowTitle)
                .foregroundStyle(CapyTheme.ink)
            Spacer(minLength: CapyTheme.space8)
            Text(verbatim: shown.map { $0.0.text($0.1) }.joined(separator: " · "))
                .font(.capyCaption)
                .monospacedDigit()
                .foregroundStyle(CapyTheme.muted)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Values known from an earlier day (issue #631): a date before today and any of the six values.
/// Save stays disabled until at least one value is filled in and every filled one is valid.
private struct PowerProfileEntrySheet: View {
    /// The last day earlier values may start on.
    let latestDay: Date
    let onSave: (PowerProfile, Date) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var day: Date
    @State private var texts: [PowerProfile.Value: String] = [:]

    init(latestDay: Date, onSave: @escaping (PowerProfile, Date) -> Void) {
        self.latestDay = latestDay
        self.onSave = onSave
        _day = State(initialValue: latestDay)
    }

    var body: some View {
        Form {
            Section {
                DatePicker("From", selection: $day, in: ...latestDay, displayedComponents: .date)
            } footer: {
                Text("From the test day of your current values on, those apply; change them in the power profile.")
            }
            Section {
                ForEach(PowerProfile.Value.allCases, id: \.self) { value in
                    HStack {
                        Text(value.shortTitle)
                        Spacer(minLength: CapyTheme.space8)
                        TextField(String(localized: "–"), text: Binding(
                            get: { texts[value] ?? "" },
                            set: { texts[value] = $0 }
                        ))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .font(.capyNum)
                        .frame(maxWidth: 72)
                        Text(value.reference == nil ? "bpm" : "W")
                            .foregroundStyle(CapyTheme.muted)
                    }
                }
            } footer: {
                Text("Fill in only what you know; the rest stays as before.")
            }
        }
        .textCase(nil)
        .capyListBackground()
        .navigationTitle("Earlier values")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    guard let values else { return }
                    onSave(values, day)
                    dismiss()
                }
                .disabled(values == nil)
            }
        }
    }

    /// The typed values; nil while none is filled in or a filled one is out of range.
    private var values: PowerProfile? {
        var values = PowerProfile()
        for value in PowerProfile.Value.allCases {
            let text = (texts[value] ?? "").trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            let range: ClosedRange<Int> = switch value {
            case .maxHeartRate: PowerProfile.maxHeartRateRange
            case .thresholdHeartRate: PowerProfile.thresholdHeartRateRange
            case .sprint, .anaerobic, .map, .threshold: PowerProfile.wattsRange
            }
            guard let amount = Int(text), range.contains(amount) else { return nil }
            values.setValue(amount, for: value)
        }
        return values.isEmpty ? nil : values
    }
}
