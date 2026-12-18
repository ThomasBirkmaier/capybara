import SwiftUI
import SwiftData
import CapybaraTraining

/// Settings › Power profile › History (issue #631): the power profile over time, like a 1RM's
/// history. Each entry applies from its date until a later one changes a value; a ride is evaluated
/// with the values of its day. "Add" enters values known from an earlier day (an old FTP test, say);
/// adding on a day that has an entry merges into it. Swipe to delete. Before the first entry the
/// app estimates FTP, LTHR and the maximum heart rate from the rides of the time. On top, FTP, MAP,
/// LTHR and the aerobic power over time with their estimates (`PowerProfileHistoryCharts`), like a
/// lift's 1RM chart; Progress › Power profile shows the same charts.
struct PowerProfileHistoryScreen: View {
    @Query private var profiles: [AthleteProfile]
    @Query private var days: [TrainingDay]
    @Query private var activities: [ExternalActivity]
    @Environment(\.modelContext) private var modelContext

    @State private var showsAdd = false
    @State private var pendingDeletion: PowerProfileHistory.Entry?
    /// Issue #712: the estimate from the heart rate at steady power, for the charts; worked out
    /// once when the screen opens, since nothing on it changes what it rests on.
    @State private var estimate: ThresholdEstimate.Standing?

    private var profile: AthleteProfile? { profiles.ownProfile }

    private var history: PowerProfileHistory { profile?.powerProfileHistory ?? PowerProfileHistory() }

    var body: some View {
        List {
            Section {
                PowerProfileHistoryCharts(
                    timeline: PowerProfileTimeline(profile: profile, days: days, activities: activities),
                    heartRatePoints: estimate?.series ?? [], aerobicHeartRate: estimate?.aerobicHeartRate
                )
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            if history.entries.isEmpty {
                Section {
                    CapyEmptyState.row("Save your power profile, or add values you knew earlier.", systemImage: "bolt")
                        .capyListRow()
                }
            } else {
                Section {
                    ForEach(history.entries.reversed()) { entry in
                        row(entry)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    pendingDeletion = entry
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                            .capyListRow()
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: CapyTheme.space8) {
                        Text("Each entry applies from its date until a later one changes a value.")
                        Text("Before the first entry, rides use values estimated from the rides of that time.")
                        Text("FTP: best 20 min of the two years before, older rides fading slowly.")
                        Text("LTHR: highest 20-min heart rate of a hard ride in five years, older ones fading.")
                        Text("Max HR: highest of the five years before, older ones fading.")
                        Text("Estimated values are marked on the ride.")
                    }
                }
            }
        }
        .textCase(nil)
        .capyListBackground()
        .onAppear {
            if estimate == nil {
                estimate = ThresholdEstimate.standing(profile: profile, days: days, activities: activities)
            }
        }
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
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
