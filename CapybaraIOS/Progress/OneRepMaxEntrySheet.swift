import SwiftUI
import CapybaraTraining

/// Collects a 1RM value plus its effective date (default today; earlier dates backfill). Used both
/// to add a new entry and — pre-filled via `initialKilograms`/`initialDate` — to edit an existing
/// change-point. The value is set with the same `ValueStepCell` as training mode — chevrons/drag
/// step it on the loadable-weight grid, and (issue #355) a tap opens the inline decimal keypad
/// (`opensKeypadOnTap`) for typing an exact value directly instead of stepping to it.
struct OneRepMaxEntrySheet: View {
    let title: LocalizedStringKey
    let onSave: (Double, Date) -> Void

    @Environment(\.dismiss) private var dismiss
    var prefs = WeightUnitPreference()
    @State private var kilograms: Double
    @State private var date: Date

    init(
        title: LocalizedStringKey,
        initialKilograms: Double? = nil,
        initialDate: Date = Date(),
        seedKilograms: Double,
        onSave: @escaping (Double, Date) -> Void
    ) {
        self.title = title
        self.onSave = onSave
        _kilograms = State(initialValue: initialKilograms ?? seedKilograms)
        _date = State(initialValue: initialDate)
    }

    private var canSave: Bool {
        kilograms > 0
    }

    var body: some View {
        List {
            Section {
                HStack {
                    Spacer()
                    ValueStepCell(
                        text: IOSFormat.weight(kilograms, unit: prefs.unit),
                        unit: prefs.unit.unitLabel,
                        isHighlighted: true,
                        isEnabled: true,
                        fieldName: String(localized: "1RM"),
                        onStep: { delta in
                            kilograms = TrainingSessionModel.steppedWeight(
                                from: kilograms, delta: delta, stepKg: prefs.effectiveStepKg
                            )
                        },
                        onEditValue: { value in
                            // The cell displays/enters in the athlete's chosen unit; convert
                            // back to kg (canonical storage) and clamp/round like the training
                            // sheet's weight keypad (`TrainingSessionModel.setWeight`).
                            kilograms = max(0, SetWheelOptions.rounded(prefs.unit.toKg(value)))
                        },
                        opensKeypadOnTap: true
                    )
                    Spacer()
                }
                .capyListRow()
            } header: {
                Text("One-rep max")
            }
            Section {
                CapyDatePicker("Effective date", selection: $date, in: ...Date())
                    .capyListRow()
            } footer: {
                Text("Applies from this date; past sessions keep the value that was valid then.")
            }
        }
        .textCase(nil)
        .capyListBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    onSave(kilograms, date)
                    dismiss()
                }
                .disabled(!canSave)
            }
        }
    }
}
