import SwiftUI
import SwiftData
import CapybaraTraining

/// Quick "new exercise" from the picker or the library (issue #522): the name plus three plain
/// questions — what a set records, whether it has an own 1RM, which muscles it trains. Variation
/// with factor, exact muscle shares and the kind live behind "More options", which pushes the
/// full `ExerciseEditScreen` seeded with the answers given so far.
struct QuickExerciseCreateSheet: View {
    let initialName: String
    /// Issue #579: the profile the exercise is created for; nil = the athlete's own.
    var profileID: UUID?
    var onCreated: ((Exercise) -> Void)?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var profiles: [AthleteProfile]

    @State private var draft = QuickExerciseDraft(name: "")
    @State private var loaded = false
    @State private var showAdvanced = false

    private var profile: AthleteProfile? {
        profiles.profile(id: profileID)
    }

    private var profileExercises: [Exercise] {
        allMetrics.filter { $0.profile?.id == profile?.id }
    }

    /// Same rule as the full editor: names are unique per profile, case-insensitively.
    private var isDuplicateName: Bool {
        ExercisePicking.creatableName(for: draft.name, in: profileExercises) == nil
            && !draft.trimmedName.isEmpty
    }

    private var canSave: Bool {
        profile != nil && !draft.trimmedName.isEmpty && !isDuplicateName
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("e.g. Belt Squat", text: $draft.name)
                        .capyListRow()
                } header: {
                    Text("Name")
                } footer: {
                    if isDuplicateName {
                        Text("An exercise with this name already exists.")
                    }
                }

                Section {
                    Picker("Each set records", selection: $draft.measure) {
                        Text("Weight").tag(QuickExerciseDraft.Measure.weight)
                        Text("Bodyweight").tag(QuickExerciseDraft.Measure.bodyweight)
                        Text("Time").tag(QuickExerciseDraft.Measure.time)
                    }
                    .pickerStyle(.segmented)
                    .capyListRow()
                    if draft.measure == .weight {
                        Toggle("Has its own 1RM", isOn: $draft.hasOneRM)
                            .capyListRow()
                    }
                } header: {
                    Text("Each set records")
                } footer: {
                    if draft.measure == .weight {
                        if draft.hasOneRM {
                            // swiftlint:disable:next line_length
                            Text("Gets weight suggestions and record detection — set the 1RM under Progress → 1-rep maxes.")
                        } else {
                            Text("No 1RM — the planned weight is entered by hand.")
                        }
                    }
                }

                Section {
                    ForEach(MuscleGroup.allCases, id: \.self) { group in
                        muscleRow(group)
                    }
                } header: {
                    Text("Muscles")
                } footer: {
                    Text("Optional. Picked muscles share the volume equally; exact shares are under More options.")
                }

                Section {
                    Button("More options…") { showAdvanced = true }
                        .capyListRow()
                }
            }
            .textCase(nil)
            .capyListBackground()
            .navigationTitle("New exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!canSave)
                }
            }
            .navigationDestination(isPresented: $showAdvanced) {
                ExerciseEditScreen(exercise: nil, seed: draft, showsCancel: false, profileID: profileID) { created in
                    finish(created)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                draft.name = initialName
            }
        }
    }

    private func muscleRow(_ group: MuscleGroup) -> some View {
        let isOn = draft.muscles.contains(group)
        return Button {
            if isOn { draft.muscles.remove(group) } else { draft.muscles.insert(group) }
        } label: {
            HStack {
                Text(group.displayName)
                    .foregroundStyle(CapyTheme.ink)
                Spacer()
                if isOn {
                    Image(systemName: "checkmark")
                        .foregroundStyle(CapyTheme.accentText)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .capyListRow()
    }

    private func save() {
        guard canSave, let profile else { return }
        let exercise = Exercise()
        exercise.sortOrder = profileExercises.count
        exercise.profile = profile
        modelContext.insert(exercise)
        draft.apply(to: exercise)
        modelContext.saveChanges()
        finish(exercise)
    }

    private func finish(_ exercise: Exercise) {
        onCreated?(exercise)
        dismiss()
    }
}
