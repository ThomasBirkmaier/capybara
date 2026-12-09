import SwiftUI
import CapybaraTraining

/// The end of a ride (issue #448): the rider confirms the duration and types in average power,
/// average heart rate and RPE. Every value but the duration is optional. Also serves "Log ride"
/// for a ride done without the app. Issue #449: what the devices measured is shown instead of
/// its input field; only RPE stays manual then.
struct RideSummarySheet: View {
    /// Prefilled duration in seconds.
    let duration: TimeInterval
    /// The stored result of an earlier finish, to start from after a reopen.
    var previous: RideResult?
    /// The live ride's measured figures; nil without devices.
    var measured: RideMetrics.Totals?
    /// Issue #828: the segments the rider skipped on the live ride, with their names, so a skip
    /// shows before the ride is saved and not only later in the review.
    var skipped: [SkippedSegment] = []
    let onSave: (RideDayActions.Entry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var minutesText = ""
    @State private var powerText = ""
    @State private var heartRateText = ""
    @State private var rpe: Int?
    @State private var didPrefill = false
    @FocusState private var focusedField: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field(String(localized: "Duration"), unit: String(localized: "min"), text: $minutesText)
                    if let power = measured?.avgPower {
                        measuredRow(TargetCorridor.Metric.power.title, power, unit: TargetCorridor.Metric.power.unit)
                    } else {
                        field(
                            TargetCorridor.Metric.power.title, unit: TargetCorridor.Metric.power.unit, text: $powerText
                        )
                    }
                    if let normalized = measured?.normalizedPower {
                        measuredRow(
                            String(localized: "Normalized power"), normalized, unit: TargetCorridor.Metric.power.unit
                        )
                    }
                    if let cadence = measured?.avgCadence {
                        measuredRow(
                            TargetCorridor.Metric.cadence.title, cadence, unit: TargetCorridor.Metric.cadence.unit
                        )
                    }
                    if let heartRate = measured?.avgHeartRate {
                        measuredRow(
                            TargetCorridor.Metric.heartRate.title, heartRate, unit: TargetCorridor.Metric.heartRate.unit
                        )
                    } else {
                        field(
                            TargetCorridor.Metric.heartRate.title, unit: TargetCorridor.Metric.heartRate.unit,
                            text: $heartRateText
                        )
                    }
                    Picker("RPE", selection: $rpe) {
                        Text(verbatim: "–").tag(Int?.none)
                        ForEach(1...10, id: \.self) { value in
                            Text(verbatim: "\(value)").tag(Int?.some(value))
                        }
                    }
                } footer: {
                    if measured == nil {
                        Text("Average power and heart rate are optional. Leave them empty if you don't know them.")
                    } else {
                        Text("Averages measured by your devices.")
                    }
                }
                if !skipped.isEmpty {
                    skippedSection
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(CapyTheme.background)
            .navigationTitle("Finish ride")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(enteredMinutes == nil)
                }
                // The number pad has no return key.
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = false }
                }
            }
            .onAppear(perform: prefill)
        }
        .presentationDetents([.medium, .large])
    }

    private var skippedSection: some View {
        Section {
            ForEach(skipped, id: \.skip.index) { segment in
                LabeledContent {
                    Text(verbatim: "\(IOSFormat.stopwatch(segment.skip.ridden)) / "
                        + IOSFormat.stopwatch(TimeInterval(segment.skip.planned)))
                        .font(.capyNum)
                        .foregroundStyle(.primary)
                } label: {
                    Text(segment.name)
                    Text("Skipped at \(IOSFormat.stopwatch(segment.skip.skippedAt))")
                }
            }
        } header: {
            Text("Skipped")
        }
    }

    private func field(_ title: String, unit: String, text: Binding<String>) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: CapyTheme.space8)
            TextField(String(localized: "–"), text: text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .font(.capyNum)
                .frame(maxWidth: 96)
                .focused($focusedField)
            Text(unit)
                .foregroundStyle(.secondary)
        }
    }

    private func measuredRow(_ title: String, _ value: Double, unit: String) -> some View {
        LabeledContent {
            Text(verbatim: "\(Int(clampingRounded: value)) \(unit)")
                .font(.capyNum)
                .foregroundStyle(.primary)
        } label: {
            Text(title)
        }
    }

    private var prefilledMinutes: Int { Int(clampingRounded: duration / 60) }

    /// The typed duration; nil while empty or not a positive whole number.
    private var enteredMinutes: Int? {
        guard let value = Int(minutesText.trimmingCharacters(in: .whitespaces)), value > 0 else { return nil }
        return value
    }

    private func positive(_ text: String) -> Double? {
        guard let value = Double(text.trimmingCharacters(in: .whitespaces)), value > 0 else { return nil }
        return value
    }

    private func prefill() {
        guard !didPrefill else { return }
        didPrefill = true
        minutesText = String(max(prefilledMinutes, 1))
        if let previous {
            powerText = previous.avgPower.map { String(Int(clampingRounded: $0)) } ?? ""
            heartRateText = previous.avgHeartRate.map { String(Int(clampingRounded: $0)) } ?? ""
            rpe = previous.rpe.map { Int(clampingRounded: $0) }
        }
    }

    private func save() {
        guard let minutes = enteredMinutes else { return }
        // An untouched duration keeps the exact stopwatch seconds instead of the rounded minutes.
        let seconds = minutes == max(prefilledMinutes, 1) && duration > 0 ? duration : TimeInterval(minutes * 60)
        onSave(RideDayActions.Entry(
            durationSeconds: seconds, avgPower: positive(powerText),
            avgHeartRate: positive(heartRateText), rpe: rpe.map(Double.init)
        ))
        dismiss()
    }
}

/// One segment the rider skipped, as the summary lists it (issue #828).
struct SkippedSegment {
    let name: String
    let skip: RideSkipGuard.Skipped
}
