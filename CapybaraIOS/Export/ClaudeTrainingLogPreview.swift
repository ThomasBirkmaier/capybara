import SwiftUI
import CapybaraTraining

/// The preview of a hand-filled weekly sheet Claude read (issue #589), inside
/// `ClaudePlanImportSheet`: block and week, the warnings, Claude's note, possible new 1RMs to
/// adopt, and per day its date and the sets as read. Values Claude wasn't sure about are marked;
/// tapping a set hands it to `editing`, for which the sheet presents `ClaudeLoggedSetEditor`; the
/// corrected set counts as checked. "Log sheet" (the sheet's toolbar) logs exactly what is shown.
struct ClaudeTrainingLogPreview: View {
    let log: InterchangeValidatedTrainingLog
    let records: [SessionLogStore.OneRepMaxPR]
    @Binding var adoptedRecords: Set<UUID>
    /// Set when "Log sheet" found the data changed since the preview.
    let importError: String?
    /// Set when a correction made the sheet invalid (it was not applied).
    let correctionError: String?
    /// The set tapped for correction; the import sheet presents the editor for it.
    @Binding var editing: EditTarget?
    var prefs = WeightUnitPreference()

    struct EditTarget: Identifiable {
        let day: Int
        let exercise: Int
        let set: Int
        let target: SetTarget
        let load: SetLoad
        let name: String
        let values: InterchangeTrainingLog.LoggedValues
        var id: String { "\(day)-\(exercise)-\(set)" }
    }

    var body: some View {
        overviewSection
        noticeSections
        if !records.isEmpty {
            recordsSection
        }
        ForEach(log.days, id: \.dayId) { day in
            daySection(day)
        }
    }

    // MARK: - Sections

    private var overviewSection: some View {
        Section {
            VStack(alignment: .leading, spacing: CapyTheme.space4) {
                Text(verbatim: log.blockName.isEmpty ? String(localized: "Unnamed block") : log.blockName)
                    .font(.capyCardTitle)
                Text(verbatim: overviewLine)
                    .font(.subheadline)
                    .foregroundStyle(CapyTheme.muted)
                if let source = log.log.source, !source.isEmpty {
                    Text("From \(source)")
                        .font(.caption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
            .capyListRow()
        } footer: {
            Text("The sets are logged into these days as if you had logged them here.")
        }
    }

    @ViewBuilder
    private var noticeSections: some View {
        if let message = importError ?? correctionError {
            Section {
                issueLabel(message, isError: true)
                    .capyListRow()
            }
        }
        if log.uncertainSetCount > 0 {
            Section {
                Label {
                    Text(log.uncertainSetCount == 1
                        ? "1 set has values Claude couldn't read for sure. Tap to check."
                        : "\(log.uncertainSetCount) sets have values Claude couldn't read for sure. Tap to check.")
                    .font(.footnote)
                } icon: {
                    Image(systemName: "questionmark.circle.fill")
                        .foregroundStyle(CapyTheme.cautionText)
                }
                .capyListRow()
            }
        }
        let otherWarnings = log.warnings.filter { $0.code != .logUncertainValues }
        if !otherWarnings.isEmpty {
            Section("Warnings") {
                ForEach(Array(otherWarnings.enumerated()), id: \.offset) { _, warning in
                    issueLabel(warning.line, isError: false)
                        .capyListRow()
                }
            }
        }
        if let note = log.log.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            Section("Claude's note") {
                Text(verbatim: note)
                    .font(.callout)
                    .capyListRow()
            }
        }
    }

    private var recordsSection: some View {
        Section {
            ForEach(records) { record in
                Toggle(isOn: Binding(
                    get: { adoptedRecords.contains(record.id) },
                    set: { isOn in
                        if isOn { adoptedRecords.insert(record.id) } else { adoptedRecords.remove(record.id) }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: "\(record.exerciseName): \(weightText(record.newValue))")
                        Text(verbatim: recordSource(record))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(CapyTheme.muted)
                    }
                }
                .tint(CapyTheme.controlTint)
                .capyListRow()
            }
        } header: {
            Text("New 1RM")
        } footer: {
            Text("Switched on, the new 1RM counts from the day of its set, as after a strong set in training.")
        }
    }

    private func daySection(_ day: InterchangeValidatedTrainingLog.Day) -> some View {
        Section {
            if day.isSkipped {
                Text("Skipped, not trained")
                    .font(.callout)
                    .foregroundStyle(CapyTheme.muted)
                    .capyListRow()
            }
            if let note = day.note {
                Text("Note: \(note)")
                    .font(.caption)
                    .foregroundStyle(CapyTheme.muted)
                    .capyListRow()
            }
            ForEach(day.exercises, id: \.index) { exercise in
                exerciseRows(exercise, day: day)
            }
        } header: {
            HStack(spacing: CapyTheme.space4) {
                Text(verbatim: dayText(day.date, besides: day.plannedDate))
                if day.movesDate {
                    Text("moved from \(dayText(day.plannedDate, besides: day.date))")
                        .foregroundStyle(CapyTheme.accentText)
                }
            }
        }
    }

    @ViewBuilder
    private func exerciseRows(
        _ exercise: InterchangeValidatedTrainingLog.Exercise, day: InterchangeValidatedTrainingLog.Day
    ) -> some View {
        HStack(spacing: CapyTheme.space4) {
            Text(verbatim: exercise.name)
                .font(.body.weight(.semibold))
            if exercise.isExtra {
                Text("Extra")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(CapyTheme.accentText)
            }
        }
        .capyListRow()
        // Review import 9: what Claude read beside the exercise goes into its note, so it shows here.
        if let note = exercise.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            Text("Note: \(note)")
                .font(.caption)
                .foregroundStyle(CapyTheme.muted)
                .capyListRow()
        }
        ForEach(Array(exercise.sets.enumerated()), id: \.offset) { setIndex, values in
            Button {
                editing = EditTarget(
                    day: day.index, exercise: exercise.index, set: setIndex, target: exercise.target,
                    load: exercise.load, name: exercise.name, values: values
                )
            } label: {
                setRow(number: setIndex + 1, values: values, exercise: exercise)
            }
            .buttonStyle(.capyPress)
            .capyListRow()
            .accessibilityHint(Text("Correct this set"))
        }
    }

    /// "1   140 kg × 5   @ 7" with every uncertain value in orange and a question mark.
    private func setRow(
        number: Int, values: InterchangeTrainingLog.LoggedValues, exercise: InterchangeValidatedTrainingLog.Exercise
    ) -> some View {
        let uncertain = values.uncertainFields
        return HStack(spacing: CapyTheme.space8) {
            Text(verbatim: "\(number)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CapyTheme.muted)
                .frame(minWidth: 18, alignment: .leading)
            if let weight = weightCell(values, load: exercise.load) {
                valueText(weight, isUncertain: uncertain.contains(.weight))
            }
            if exercise.target == .time {
                valueText(
                    IOSFormat.hold(values.durationSeconds ?? 0), isUncertain: uncertain.contains(.durationSeconds)
                )
            } else {
                valueText("× \(values.reps ?? 0)", isUncertain: uncertain.contains(.reps))
            }
            if let rpe = values.rpe {
                valueText("@ \(IOSFormat.rpe(rpe))", isUncertain: uncertain.contains(.rpe))
            } else if uncertain.contains(.rpe) {
                valueText("@ ?", isUncertain: true)
            }
            Spacer(minLength: 0)
            if values.isUncertain {
                Image(systemName: "questionmark.circle.fill")
                    .foregroundStyle(CapyTheme.cautionText)
                    .accessibilityLabel(Text("Uncertain"))
            } else {
                Image(systemName: "pencil")
                    .font(.caption)
                    .foregroundStyle(CapyTheme.faint)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }

    private func valueText(_ text: String, isUncertain: Bool) -> some View {
        Text(verbatim: text)
            .font(.callout.weight(isUncertain ? .semibold : .regular))
            .monospacedDigit()
            .foregroundStyle(isUncertain ? CapyTheme.cautionText : CapyTheme.ink)
    }

    private func weightCell(_ values: InterchangeTrainingLog.LoggedValues, load: SetLoad) -> String? {
        switch load {
        case .loaded:
            return weightText(values.weight ?? 0)
        case .bodyweightPlus:
            let added = values.weight ?? 0
            return added > 0 ? "\(IOSFormat.addedWeight(added, unit: prefs.unit)) \(prefs.unit.unitLabel)" : "BW"
        case .bodyweight:
            return nil
        }
    }

    // MARK: - Text

    /// "W2 · 3 days · 24 sets".
    private var overviewLine: String {
        let trained = log.days.filter { !$0.isSkipped }.count
        return [log.weekName, CountText.days(trained), CountText.sets(log.setCount)]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func recordSource(_ record: SessionLogStore.OneRepMaxPR) -> String {
        let set = "\(weightText(record.sourceWeight)) × \(record.sourceReps) @ \(IOSFormat.rpe(record.sourceRPE))"
        return String(localized: "From \(set) · now \(weightText(record.currentValue))")
    }

    /// Issue #919: the year shows when it isn't this year's or differs from `other` (the planned
    /// or the trained date), so a wrong year on a sheet stands out.
    private func dayText(_ date: Date, besides other: Date) -> String {
        let calendar = Calendar.current
        let year = calendar.component(.year, from: date)
        let showsYear = year != calendar.component(.year, from: Date())
            || year != calendar.component(.year, from: other)
        let format = Date.FormatStyle.dateTime.weekday(.wide).day().month(.abbreviated)
        return date.formatted(showsYear ? format.year() : format)
    }

    private func weightText(_ kilograms: Double) -> String {
        "\(IOSFormat.weight(kilograms, unit: prefs.unit)) \(prefs.unit.unitLabel)"
    }

    private func issueLabel(_ text: String, isError: Bool) -> some View {
        Label {
            Text(verbatim: text)
                .font(.footnote)
        } icon: {
            Image(systemName: isError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(isError ? CapyTheme.destructive : CapyTheme.cautionText)
        }
    }
}

/// Corrects one set of a hand-filled sheet before it is logged (issue #589): the weight in the
/// display unit, the reps or hold time, and the RPE. Save is disabled while a value the exercise
/// needs is missing.
struct ClaudeLoggedSetEditor: View {
    let target: ClaudeTrainingLogPreview.EditTarget
    let unit: UnitSystem
    let onSave: (InterchangeTrainingLog.LoggedValues) -> Void

    @Environment(\.dismiss) private var dismiss
    /// In the display unit; 0 = none.
    @State private var weight: Double
    @State private var reps: Int
    @State private var seconds: Int
    @State private var rpe: Double?

    /// No RPE, then 6–10 in the app's half steps.
    private static let rpeChoices: [Double] = Array(
        stride(from: RPETable.minRPE, through: RPETable.maxRPE, by: PlanEditor.rpeStep)
    )

    init(
        target: ClaudeTrainingLogPreview.EditTarget, unit: UnitSystem,
        onSave: @escaping (InterchangeTrainingLog.LoggedValues) -> Void
    ) {
        self.target = target
        self.unit = unit
        self.onSave = onSave
        _weight = State(initialValue: target.values.weight.map { unit.fromKg($0) } ?? 0)
        _reps = State(initialValue: target.values.reps ?? 0)
        _seconds = State(initialValue: Int((target.values.durationSeconds ?? 0).rounded()))
        _rpe = State(initialValue: target.values.rpe)
    }

    var body: some View {
        NavigationStack {
            Form { fields }
                .textCase(nil)
                .capyListBackground()
                .navigationTitle(Text(verbatim: target.name))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            onSave(values)
                            dismiss()
                        }
                        .disabled(!isComplete)
                    }
                }
        }
        .presentationDetents([.medium])
    }

    @ViewBuilder
    private var fields: some View {
        if target.load != .bodyweight {
            Section {
                HStack {
                    TextField(weightLabel, value: $weight, format: .number)
                        .keyboardType(.decimalPad)
                        .monospacedDigit()
                    Text(verbatim: unit.unitLabel)
                        .foregroundStyle(CapyTheme.muted)
                }
                .capyListRow()
            } header: {
                Text(verbatim: weightLabel)
            }
        }
        Section {
            if target.target == .time {
                Stepper(value: $seconds, in: 0...3_600, step: 5) {
                    Text(verbatim: IOSFormat.hold(Double(seconds)))
                        .monospacedDigit()
                }
                .capyListRow()
            } else {
                Stepper(value: $reps, in: 0...InterchangeHistoryValidator.repsRange.upperBound) {
                    Text(verbatim: CountText.reps(reps))
                        .monospacedDigit()
                }
                .capyListRow()
            }
        }
        Section {
            Picker("RPE", selection: $rpe) {
                Text("None").tag(Double?.none)
                ForEach(Self.rpeChoices, id: \.self) { value in
                    Text(verbatim: IOSFormat.rpe(value)).tag(Double?.some(value))
                }
            }
            .capyListRow()
        }
    }

    private var weightLabel: String {
        target.load == .loaded ? String(localized: "Weight") : String(localized: "Added weight")
    }

    /// What the exercise needs: kg for loaded work, reps or a hold time.
    private var isComplete: Bool {
        if target.load == .loaded, weight <= 0 { return false }
        return target.target == .time ? seconds > 0 : reps > 0
    }

    private var values: InterchangeTrainingLog.LoggedValues {
        let kilograms: Double? = switch target.load {
        case .loaded: unit.toKg(weight)
        case .bodyweightPlus: weight > 0 ? unit.toKg(weight) : nil
        case .bodyweight: nil
        }
        return InterchangeTrainingLog.LoggedValues(
            reps: target.target == .time ? nil : reps,
            weight: kilograms,
            rpe: rpe,
            durationSeconds: target.target == .time ? Double(seconds) : nil
        )
    }
}
