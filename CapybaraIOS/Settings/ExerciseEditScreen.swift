import SwiftUI
import SwiftData
import CapybaraTraining

/// One exercise: name, kind, what a set counts and its load up front, a variation's derived
/// 1RM (base × factor, required) right below; the muscle shares behind "Advanced" (issue #522).
/// The systemic load (`strainFactor`) is curated catalog data, shown read only (#506, #862). `exercise == nil` =
/// create (as a sheet with its own cancel button, or pushed from `QuickExerciseCreateSheet`'s
/// "More options", seeded with its answers and without a Cancel of its own).
struct ExerciseEditScreen: View {
    let exercise: Exercise?
    /// Seeds the create flow with the quick sheet's answers (name, kind, counts, load, muscles).
    var seed: QuickExerciseDraft?
    /// Create flow only: false when pushed onto another sheet's stack, where the back button
    /// already leads out and a Cancel would only pop.
    var showsCancel = true
    /// Issue #579, create flow: the profile the exercise is created for; nil = the athlete's own.
    /// An existing exercise always stays with its own profile.
    var profileID: UUID?
    var onCreated: ((Exercise) -> Void)?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var profiles: [AthleteProfile]
    @Query private var allPhysiology: [StrengthSnapshot]
    var prefs = WeightUnitPreference()

    @State private var name = ""
    @State private var kind: ExerciseKind = .accessory
    @State private var measurementTarget: SetTarget = .reps
    @State private var loadMode: SetLoad = .loaded
    @State private var baseId: UUID?
    @State private var factor = 0.9
    @State private var loads: [MuscleLoad] = []
    @State private var loaded = false
    /// "Advanced" (the exact muscle shares) is collapsed by default; it opens when the exercise
    /// already carries shares, so they're never out of sight once set.
    @State private var showsAdvanced = false
    /// The kind `loadOnce` set programmatically: its `onChange` echo must not reset the stored
    /// counts/load to the kind defaults (only a real pick does).
    @State private var seededKind: ExerciseKind?

    private var profile: AthleteProfile? {
        exercise?.profile ?? profiles.profile(id: profileID)
    }

    private var snapshots: [StrengthSnapshot] {
        allPhysiology.filter { $0.profile?.id == profile?.id }
    }

    private var currentSnapshot: StrengthSnapshot? {
        PhysiologyResolver.snapshot(for: Date(), in: snapshots)
    }

    /// Base candidates: main lifts (single-level derivation), excluding self. The base's own
    /// 1RM is set under Progress → 1-rep maxes; the derived value resolves live once it exists.
    private var baseCandidates: [Exercise] {
        allMetrics.filter { $0.profile?.id == profile?.id && $0.kind == .mainLift && $0.id != exercise?.id }
    }

    /// Built-in catalog exercises keep a fixed name (their catalogKey is their identity, and the
    /// name re-seeds): the name field is read-only for them, though every other field stays
    /// editable. Athlete-authored exercises (and the create flow) rename freely.
    private var isBuiltInExercise: Bool {
        guard let exercise else { return false }
        return ExerciseCatalog.isBuiltIn(exercise)
    }

    private var derivedOneRM: Double? {
        guard let baseId, let base = currentSnapshot?.oneRepMaxes[baseId] else { return nil }
        return base * factor
    }

    /// Running total of the muscle-load rows (0 when unassigned).
    private var loadSum: Int { loads.reduce(0) { $0 + $1.percent } }

    /// The exercise's profile's exercises — the compare set for duplicate-name validation.
    private var profileExercises: [Exercise] {
        allMetrics.filter { $0.profile?.id == profile?.id }
    }

    /// True while the entered name matches another exercise of the same profile
    /// (case-insensitive, whitespace-trimmed on both sides). The exercise being edited is
    /// excluded by identity, so renaming it to its own name stays valid. Pre-existing
    /// duplicates in stored data are tolerated — the rule applies at save time from now on.
    private var isDuplicateName: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        return profileExercises.contains { other in
            other.id != exercise?.id
                && other.name.trimmingCharacters(in: .whitespaces)
                    .caseInsensitiveCompare(trimmed) == .orderedSame
        }
    }

    /// weighted + time (loaded or bodyweight + weight) has no dedicated set-row UI (issue
    /// #237/#430): the training card logs a reps axis while the set-log sheet logs a time axis,
    /// so block creating that combination.
    private var isUnsupportedWeightedTime: Bool {
        measurementTarget == .time && loadMode.recordsWeight
    }

    private var canSave: Bool {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        if isDuplicateName { return false }
        if kind == .variation, baseId == nil { return false }
        if isUnsupportedWeightedTime { return false }
        // Muscle groups are optional, but if any are assigned they must sum to exactly 100 %.
        if !loads.isEmpty, loadSum != 100 { return false }
        return true
    }

    var body: some View {
        // A pushed edit screen can outlive its model by one render when the exercise is
        // deleted elsewhere — never touch a deleted @Model (see holder-view guard).
        if let exercise, exercise.isDeleted {
            Color.clear
        } else {
            form
        }
    }

    private var form: some View {
        List {
            Section {
                HStack(spacing: CapyTheme.space12) {
                    // Issue #528: the kind's round badge, as on the training and plan cards.
                    CapyIconBadge(systemImage: kind.symbolName)
                        .accessibilityHidden(true)
                    if isBuiltInExercise {
                        Text(name)
                            .font(.capyCardTitle)
                        Spacer()
                        Image(systemName: "lock.fill")
                            .font(.caption)
                            .foregroundStyle(CapyTheme.faint)
                    } else {
                        TextField("e.g. Low-Bar Squat", text: $name)
                            .font(.capyCardTitle)
                    }
                }
                .capyListRow()
            } header: {
                Text("Name")
            } footer: {
                // A built-in's name is read-only, so the two texts can never collide.
                if isBuiltInExercise {
                    Text("Built-in exercise — its name can’t be changed.")
                } else if isDuplicateName {
                    Text("An exercise with this name already exists.")
                }
            }

            Section {
                Picker("Type", selection: $kind) {
                    ForEach(ExerciseKind.allCases, id: \.self) { kindOption in
                        Text(kindOption.displayName).tag(kindOption)
                    }
                }
                .pickerStyle(.menu)
                .capyListRow()
                .onChange(of: kind) { _, newKind in
                    let isSeedEcho = newKind == seededKind
                    seededKind = nil
                    guard !isSeedEcho else { return }
                    measurementTarget = SetTarget.default(for: newKind)
                    loadMode = SetLoad.default(for: newKind)
                }
            } footer: {
                switch kind {
                case .mainLift:
                    // swiftlint:disable:next line_length
                    Text("Unlocks its own 1RM, weight suggestions, RIR progression and PR detection — set the 1RM under Progress → 1-rep maxes.")
                case .variation:
                    Text("Derives its 1RM from a main lift: base 1RM × factor.")
                case .accessory:
                    Text("No 1RM — planned weight is entered manually.")
                default:
                    Text("No 1RM — bodyweight / movement work, planned like an accessory.")
                }
            }

            Section {
                Picker("Counts", selection: $measurementTarget) {
                    ForEach(SetTarget.allCases, id: \.self) { targetOption in
                        Text(targetOption.displayName).tag(targetOption)
                    }
                }
                .pickerStyle(.menu)
                .capyListRow()
                Picker("Load", selection: $loadMode) {
                    ForEach(SetLoad.allCases, id: \.self) { loadOption in
                        Text(loadOption.displayName).tag(loadOption)
                    }
                }
                .pickerStyle(.menu)
                .capyListRow()
            } footer: {
                if isUnsupportedWeightedTime {
                    // swiftlint:disable:next line_length
                    Text(String(localized: "Timed sets with added weight aren’t supported yet — choose Reps, or set Load to Bodyweight."))
                } else {
                    // swiftlint:disable:next line_length
                    Text("What each set tracks: Reps or a held Time, with or without weight. Only Weight sets count toward tonnage; Bodyweight + weight records an optional added weight without it.")
                }
            }

            if kind == .variation {
                Section("Derived 1RM") {
                    Picker("Base exercise", selection: $baseId) {
                        Text("Choose…").tag(UUID?.none)
                        ForEach(baseCandidates) { base in
                            Text(base.name).tag(Optional(base.id))
                        }
                    }
                    .capyListRow()
                    Stepper(value: $factor, in: 0.3...1.5, step: 0.05) {
                        LabeledContent("Factor") {
                            Text(verbatim: "× \(IOSFormat.weight(factor))")
                                .monospacedDigit()
                        }
                    }
                    .capyListRow()
                    LabeledContent("Derived 1RM") {
                        if let derivedOneRM {
                            ValueUnitText(
                                IOSFormat.weight(derivedOneRM, unit: prefs.unit), unit: prefs.unit.unitLabel,
                                size: .rowValue, emphasis: .planned
                            )
                        } else {
                            Text(verbatim: "—")
                                .foregroundStyle(CapyTheme.muted)
                        }
                    }
                    .capyListRow()
                    if baseCandidates.isEmpty {
                        Text("No main lift yet — add one first.")
                            .font(.caption)
                            .foregroundStyle(CapyTheme.muted)
                            .capyListRow()
                    }
                }
            }

            // The stored exercise's value: hidden while the kind is being changed, and for holds,
            // which produce no strain.
            if let exercise, kind == exercise.kind, exercise.target == .reps,
               let load = Strain.effectiveFactor(for: exercise, allMetrics: allMetrics) {
                systemicLoadSection(load)
            }

            // Issue #431: the exercise's all-time progress, pushed onto Settings' stack. Absent in
            // the create flow (nothing logged yet).
            if let exercise, !exercise.isDeleted {
                Section {
                    NavigationLink {
                        ExerciseHistoryScreen(exercise: exercise)
                    } label: {
                        Label("All-time history", systemImage: "chart.line.uptrend.xyaxis")
                    }
                    .capyListRow()
                }
            }

            Section {
                Button {
                    withAnimation { showsAdvanced.toggle() }
                } label: {
                    HStack {
                        Text("Advanced")
                            .foregroundStyle(CapyTheme.ink)
                        Spacer()
                        Image(systemName: showsAdvanced ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(CapyTheme.muted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .capyListRow()
            } footer: {
                Text("Exact muscle shares for the muscle distribution.")
            }

            if showsAdvanced {
                muscleGroupSection
            }

        }
        .textCase(nil)
        .capyListBackground()
        .navigationTitle(exercise == nil ? String(localized: "New exercise") : name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if exercise == nil, showsCancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .disabled(!canSave)
            }
        }
        .onAppear(perform: loadOnce)
        .onChange(of: baseId) { _, newBaseId in
            seedMuscleSharesFromBase(newBaseId)
        }
    }

    /// Issue #862: the exercise's systemic load per hard set, read only — the catalog rates it,
    /// and Claude's plans change it only after the athlete confirms them in the preview.
    private func systemicLoadSection(_ load: Double) -> some View {
        Section {
            LabeledContent("Systemic load") {
                let value = load.formatted(.number.precision(.fractionLength(0...3)))
                Text(verbatim: "\(Self.levelName(SystemicLoad.level(of: load))) · \(value)")
                    .monospacedDigit()
                    .foregroundStyle(CapyTheme.muted)
            }
            .capyListRow()
        } footer: {
            // swiftlint:disable:next line_length
            Text("How much a hard set tires the whole body, from 0.05 (lateral raise) to 1.0 (squat). Claude can suggest a new value with its plan; it changes only when you import that plan.")
        }
    }

    private static func levelName(_ level: SystemicLoad.Level) -> String {
        switch level {
        case .veryLow: String(localized: "Very low")
        case .low: String(localized: "Low")
        case .moderate: String(localized: "Moderate")
        case .high: String(localized: "High")
        case .veryHigh: String(localized: "Very high")
        }
    }

    /// Weighted muscle groups: the single-source sankey + editable share rows (see
    /// `MuscleDistributionCard`). The shares must add up to exactly 100 % (or stay empty =
    /// unassigned) before the exercise can be saved. The data model carries arbitrary share
    /// dictionaries — e.g. a deadlift split across lower back, glutes, hamstrings and grip.
    private var muscleGroupSection: some View {
        Section {
            MuscleDistributionCard(exerciseName: name, loads: $loads)
                .listRowBackground(Color.clear)
                // The sibling rows' visible cards are the system row BACKGROUND frame
                // (`capyListRow`); zero horizontal insets make this row's content fill exactly
                // that frame, so the CapyCard's edges land on the same edges by construction
                // instead of a hardcoded approximation (issue #209).
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowSeparator(.hidden)
        } footer: {
            // swiftlint:disable:next line_length
            Text("Splits the exercise's sets across muscles in the muscle distribution. Leave empty to skip, or make the shares add up to 100 %.")
        }
    }

    private func loadOnce() {
        guard !loaded else { return }
        loaded = true
        guard let exercise else {
            if let seed {
                name = seed.trimmedName
                seededKind = seed.kind == kind ? nil : seed.kind
                kind = seed.kind
                measurementTarget = seed.target
                loadMode = seed.load
                loads = Self.loadRows(from: seed.muscleShares)
                showsAdvanced = !loads.isEmpty
            }
            return
        }
        name = exercise.name
        seededKind = exercise.kind == kind ? nil : exercise.kind
        kind = exercise.kind
        measurementTarget = exercise.target
        loadMode = exercise.load
        baseId = exercise.oneRMBaseExerciseId
        factor = exercise.oneRMFactor ?? 0.9
        loads = Self.loadRows(from: exercise.muscleShares)
        showsAdvanced = !loads.isEmpty
    }

    private static func loadRows(from shares: [MuscleGroup: Double]) -> [MuscleLoad] {
        MuscleShareNormalizer.rows(from: shares).map { MuscleLoad(group: $0.group, percent: $0.percent) }
    }

    /// Seeds `loads` from the newly picked base exercise's muscle shares — but only on a genuine
    /// user pick while `loads` is still empty (see `VariationShareSeed`).
    private func seedMuscleSharesFromBase(_ newBaseId: UUID?) {
        guard let base = baseCandidates.first(where: { $0.id == newBaseId }) else { return }
        guard let rows = VariationShareSeed.rows(
            isVariation: kind == .variation,
            currentRowsEmpty: loads.isEmpty,
            newBaseId: newBaseId,
            persistedBaseId: exercise?.oneRMBaseExerciseId,
            baseShares: base.muscleShares
        ) else { return }
        loads = rows.map { MuscleLoad(group: $0.group, percent: $0.percent) }
    }

    private func save() {
        // The disabled Save button is the gate; this guard just keeps a stray call
        // (e.g. a stale render racing a data change) from writing an invalid exercise.
        guard canSave, let profile else { return }
        let target: Exercise
        let isCreating = exercise == nil
        if let exercise {
            target = exercise
        } else {
            target = Exercise()
            target.sortOrder = profileExercises.count
            target.profile = profile
            modelContext.insert(target)
        }

        target.name = name.trimmingCharacters(in: .whitespaces)
        target.kind = kind
        // nil-when-default so a clean round-trip stays "follow the kind's default" rather than
        // pinning today's default forever (see Exercise.target / Exercise.load).
        target.measurementTargetRaw = measurementTarget == SetTarget.default(for: kind)
            ? nil : measurementTarget.rawValue
        target.loadModeRaw = loadMode == SetLoad.default(for: kind) ? nil : loadMode.rawValue
        target.oneRMBaseExerciseId = kind == .variation ? baseId : nil
        target.oneRMFactor = kind == .variation ? factor : nil
        // `strainFactor` is no longer edited here (issue #506: the CNS strain factor is not
        // shown anywhere); a stored value stays as it is, except that movement work still drops
        // it (it produces no strain), so a later switch back follows the kind default again.
        if !Strain.bearsStrain(kind) {
            target.strainFactor = nil
        }
        target.muscleShares = loads.isEmpty
            ? [:]
            : loads.reduce(into: [:]) { $0[$1.group] = Double($1.percent) / 100.0 }
        modelContext.saveChanges()

        // Main-lift 1RM values are managed under Progress → 1-rep maxes. Here we only clean up
        // after a demotion: a non-main-lift must not keep an own 1RM, which would shadow a
        // variation's base × factor derivation (see OneRepMax.effective).
        if kind != .mainLift, currentSnapshot?.oneRepMaxes[target.id] != nil {
            OneRepMax.record(
                nil, for: target.id, profile: profile,
                snapshots: snapshots, context: modelContext
            )
        }
        if isCreating {
            onCreated?(target)
        }
        dismiss()
    }
}
