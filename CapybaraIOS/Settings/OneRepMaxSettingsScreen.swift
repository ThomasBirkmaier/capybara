import SwiftUI
import SwiftData
import CapybaraTraining

/// The athlete's 1-rep maxes over time, on the Progress tab since issue #520 (was in Settings).
/// Lists the exercises currently
/// **tracked** as main lifts (variations derive their max via a factor, accessories carry none)
/// with their current effective value; tapping a lift opens its history where values are added
/// (with a date) and mistaken entries deleted. This is the single home for 1RM data — the
/// exercise editor's Type picker is the underlying switch, but a **Track another exercise**
/// action here (issue #353) is the discoverable entry point: it promotes an eligible exercise to
/// `.mainLift` without leaving this screen, so an athlete doesn't need to already know the picker
/// is the 1RM switch. The values themselves live here (and feed the block planner + Mac mirror).
struct OneRepMaxSettingsScreen: View {
    /// Issue #579: whose maxes; nil = the athlete's own (Progress tab), else a coached athlete's.
    var profileID: UUID?

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allClusters: [ExerciseCategory]
    @Query private var profiles: [AthleteProfile]
    @Query private var allPhysiology: [StrengthSnapshot]
    var prefs = WeightUnitPreference()

    @State private var showCandidates = false
    /// Issue #734: the athlete's load curves, learned once for this screen.
    @State private var curveMemo = LoadCurveMemo()
    /// Issue #735: bumped by a "Not now" on a factor offer, so the list of due offers is read again.
    @State private var factorDeclines = 0

    private var profile: AthleteProfile? {
        profiles.profile(id: profileID)
    }

    private var loadCurves: LoadCurves { curveMemo.curves(for: profile) }

    /// Empty while a coached athlete's screen finds no profile (just deleted), so nothing without
    /// an owner is listed or promoted.
    private var libraryExercises: [Exercise] {
        guard profile != nil || profileID == nil else { return [] }
        return ExerciseLibrary.exercises(for: profile, allMetrics: allMetrics, allClusters: allClusters)
    }

    private var mainLifts: [Exercise] {
        libraryExercises
            .filter { $0.kind == .mainLift }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Exercises eligible to be promoted (issue #353) — offered by the **Track another exercise**
    /// action below the list.
    private var candidates: [Exercise] {
        OneRepMaxCandidates.promotable(from: libraryExercises)
    }

    private var snapshots: [StrengthSnapshot] {
        allPhysiology.filter { $0.profile?.id == profile?.id }
    }

    private var currentSnapshot: StrengthSnapshot? {
        PhysiologyResolver.snapshot(for: Date(), in: snapshots)
    }

    /// The running estimate of each main lift that has one (issue #664), by exercise id, read
    /// with the lift's load curve (issue #734).
    private var estimates: [UUID: OneRepMaxEstimate.Current] {
        let all = OneRepMaxEstimate.liftEstimates(
            mainLifts, allMetrics: allMetrics, snapshot: currentSnapshot, block: nil,
            oneRMIncrement: prefs.oneRMIncrementKg, curves: loadCurves
        )
        return Dictionary(all.map { ($0.id, $0.current) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        let estimates = self.estimates
        let curves = loadCurves
        List {
            if mainLifts.isEmpty {
                Section {
                    // "Track another exercise" below is the way forward (issue #960).
                    CapyEmptyState.row("Your main lifts and their 1-rep max appear here.", systemImage: "scalemass")
                        .capyListRow()
                }
            } else {
                Section {
                    ForEach(mainLifts) { lift in
                        NavigationLink {
                            OneRepMaxHistoryScreen(exercise: lift)
                        } label: {
                            row(lift, estimate: estimates[lift.id], learned: curves.learned(for: lift))
                        }
                        .capyListRow()
                    }
                } footer: {
                    Text("New values apply from their date; past trainings keep the value that was valid then.")
                }
            }

            factorProposalsSection(curves: curves)

            Section {
                trackAnotherRow
            }
        }
        .textCase(nil)
        .capyListBackground()
        .navigationTitle("1-rep maxes")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showCandidates) {
            OneRepMaxCandidateSheet(candidates: candidates) { exercise in
                promote(exercise)
            }
        }
    }

    /// Issue #735: the variations whose own sets clearly disagree with their factor, under the
    /// name of their base lift, each with the offer to use the learned factor. Empty, the
    /// section isn't there.
    @ViewBuilder private func factorProposalsSection(curves: LoadCurves) -> some View {
        let library = libraryExercises
        let names = Dictionary(library.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let due = dueFactors(library, curves: curves)
            .sorted { (names[$0.baseId] ?? "", $0.name) < (names[$1.baseId] ?? "", $1.name) }
        if !due.isEmpty {
            Section {
                ForEach(due) { factor in
                    if let variation = library.first(where: { $0.id == factor.id }) {
                        VariationFactorLine(
                            variation: variation, factor: factor, baseName: names[factor.baseId] ?? "",
                            onDeclined: { factorDeclines += 1 }
                        )
                        .capyListRow()
                    }
                }
            } header: {
                Text("Variation factors")
            } footer: {
                Text("Each variation's own sets, measured against its main lift's estimate.")
            }
        }
    }

    /// The variations among `library` with an offer to show (`VariationFactorDeclines.offer`).
    private func dueFactors(_ library: [Exercise], curves: LoadCurves) -> [FactorEstimate.VariationFactor] {
        _ = factorDeclines
        return FactorEstimate.variationFactors(library, curves: curves).values
            .filter { VariationFactorDeclines.offer(for: $0) != nil }
    }

    /// **Track another exercise** (issue #353): presents `OneRepMaxCandidateSheet` listing every
    /// eligible exercise (loaded, not already a main lift, no derivation base) so an athlete can
    /// promote one without first knowing the exercise editor's Type picker is the 1RM switch.
    private var trackAnotherRow: some View {
        Button {
            showCandidates = true
        } label: {
            Label("Track another exercise", systemImage: "plus")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(CapyTheme.accentText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .capyListRow()
    }

    /// Promotes `exercise` to `.mainLift` — deliberately the ONLY field this writes. It does not
    /// re-seed `measurementTarget`/`loadMode` the way `ExerciseEditScreen`'s kind `onChange`
    /// does, so a promoted lift keeps its curated axes and strain factor.
    private func promote(_ exercise: Exercise) {
        exercise.kind = .mainLift
        modelContext.saveChanges()
    }

    private func row(
        _ lift: Exercise, estimate: OneRepMaxEstimate.Current?, learned: LoadCurve.Learned?
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(lift.name)
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.ink)
                Spacer()
                if let current = OneRepMax.effective(
                    for: lift, allMetrics: allMetrics, snapshot: currentSnapshot
                ) {
                    VStack(alignment: .trailing, spacing: 2) {
                        ValueUnitText(
                            IOSFormat.weight(current, unit: prefs.unit), unit: prefs.unit.unitLabel, size: .rowValue
                        )
                        if let caption = currentSnapshot?.oneRMSources[lift.id]?.caption {
                            Text(verbatim: caption)
                                .font(.caption2)
                                .foregroundStyle(CapyTheme.muted)
                        }
                    }
                } else {
                    Text("Not set")
                        .foregroundStyle(CapyTheme.muted)
                }
            }
            if let estimate {
                Text(verbatim: estimate.summaryText(unit: prefs.unit))
                    .font(.caption)
                    .foregroundStyle(CapyTheme.muted)
                    .monospacedDigit()
            }
            if learned != nil {
                LoadCurveLine(learned: learned)
            }
        }
    }
}

// MARK: - Per-lift history

/// The 1RM history of one main lift: a dated list of value changes, newest first. Add a new
/// value (defaulting to today, backfilling with the date picker), tap an entry to correct its
/// value or date, or delete a mistaken entry.
struct OneRepMaxHistoryScreen: View {
    let exercise: Exercise

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var profiles: [AthleteProfile]
    @Query private var allPhysiology: [StrengthSnapshot]
    @Query private var allBlocks: [TrainingBlock]
    var prefs = WeightUnitPreference()

    @State private var showAdd = false
    @State private var pendingEdit: OneRepMax.OneRepMaxChange?
    @State private var pendingDeletion: OneRepMax.OneRepMaxChange?

    /// The lift's own athlete (issue #579), else the own profile.
    private var profile: AthleteProfile? {
        exercise.profile ?? profiles.ownProfile
    }

    private var snapshots: [StrengthSnapshot] {
        allPhysiology.filter { $0.profile?.id == profile?.id }
    }

    private var currentSnapshot: StrengthSnapshot? {
        PhysiologyResolver.snapshot(for: Date(), in: snapshots)
    }

    /// Seed for a new entry: the current effective 1RM, or a sane default when there is none yet.
    private var seedKilograms: Double {
        OneRepMax.effective(for: exercise, allMetrics: allMetrics, snapshot: currentSnapshot) ?? 100
    }

    /// Change-points newest-first for display.
    private var history: [OneRepMax.OneRepMaxChange] {
        OneRepMax.changePoints(for: exercise.id, snapshots: snapshots).reversed()
    }

    var body: some View {
        // A pushed screen can outlive its model by one render when the exercise is deleted
        // elsewhere — never touch a deleted @Model (see holder-view guard).
        if exercise.isDeleted {
            Color.clear
        } else {
            content
        }
    }

    /// Whether the exercise has any completed training to chart (issue #431) — the cheap
    /// existence check, not the full points walk.
    private var hasTrainingHistory: Bool {
        ExerciseHistory.hasHistory(for: exercise)
    }

    /// The all-time charts above the change-point list, laid out like
    /// `ExerciseEditScreen.muscleGroupSection`'s card row: clear row background, zero horizontal
    /// insets (the cards bring their own padding), no separator.
    private var historyChartSection: some View {
        Section {
            VStack(spacing: 20) {
                ExerciseHistoryView(exercise: exercise, prefs: prefs)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            .listRowSeparator(.hidden)
        }
    }

    private var content: some View {
        List {
            if hasTrainingHistory {
                historyChartSection
            }
            if history.isEmpty {
                Section {
                    CapyEmptyState.row(
                        "Add your current one-rep max to start tracking it.",
                        systemImage: "chart.line.uptrend.xyaxis"
                    )
                    .capyListRow()
                }
            } else {
                Section {
                    ForEach(history) { change in
                        Button {
                            pendingEdit = change
                        } label: {
                            HStack {
                                Text(change.date.formatted(date: .abbreviated, time: .omitted))
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(verbatim: changeWeightLabel(change))
                                        .monospacedDigit()
                                        .foregroundStyle(CapyTheme.muted)
                                    if let caption = change.source.caption {
                                        Text(verbatim: caption)
                                            .font(.caption2)
                                            .foregroundStyle(CapyTheme.muted)
                                    }
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        // Plain, or the borderless list style tints the whole label —
                        // hierarchical .primary/.secondary then resolve INSIDE the tint.
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                pendingDeletion = change
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .capyListRow()
                    }
                } footer: {
                    Text("Tap an entry to edit it. Each one applies from its date onward until the next.")
                }
            }
        }
        .textCase(nil)
        .capyListBackground()
        .navigationTitle(exercise.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showAdd = true
                } label: {
                    Label("Add 1RM", systemImage: "plus")
                }
                .disabled(profile == nil)
            }
        }
        .sheet(isPresented: $showAdd) {
            NavigationStack {
                OneRepMaxEntrySheet(title: "New 1RM", seedKilograms: seedKilograms) { kilograms, date in
                    add(kilograms, at: date)
                }
            }
            .presentationDetents([.medium])
        }
        .sheet(item: $pendingEdit) { change in
            NavigationStack {
                OneRepMaxEntrySheet(
                    title: "Edit 1RM",
                    initialKilograms: change.kilograms,
                    initialDate: change.date,
                    seedKilograms: seedKilograms
                ) { kilograms, date in
                    edit(change, to: kilograms, at: date)
                }
            }
            .presentationDetents([.medium])
        }
        .confirmationDialog(
            "Delete this 1RM entry?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { change in
            Button("Delete entry", role: .destructive) {
                CapyHaptics.play(.deleteConfirmed)
                delete(change)
            }
        } message: { change in
            Text("Removes the \(changeWeightLabel(change)) entry; the previous value takes over.")
        }
    }

    /// The unit-aware weight label for a history change-point, e.g. "220.46 lb" — shared by the
    /// history row and the delete-confirmation message.
    private func changeWeightLabel(_ change: OneRepMax.OneRepMaxChange) -> String {
        "\(IOSFormat.weight(change.kilograms, unit: prefs.unit)) \(prefs.unit.unitLabel)"
    }

    private func add(_ kilograms: Double, at date: Date) {
        guard let profile else { return }
        OneRepMax.record(
            kilograms, for: exercise.id, profile: profile,
            snapshots: snapshots, context: modelContext, at: date
        )
    }

    /// Corrects an existing change-point. A same-day edit just re-records the value at that date
    /// (updated in place). A moved date is a delete-then-record: the old change-point is removed
    /// first (resetting to the prior value), then the value is recorded at the new date — both
    /// steps propagate forward, so later frozen copies stay consistent.
    private func edit(_ change: OneRepMax.OneRepMaxChange, to kilograms: Double, at newDate: Date) {
        guard let profile else { return }
        if !Calendar.current.isDate(change.date, inSameDayAs: newDate) {
            OneRepMax.removeChangePoint(
                for: exercise.id, at: change.date,
                snapshots: snapshots, context: modelContext
            )
        }
        OneRepMax.record(
            kilograms, for: exercise.id, profile: profile,
            snapshots: snapshots, context: modelContext, at: newDate
        )
    }

    /// Deleting an adopted running estimate (issue #664) also gives the athlete's blocks their
    /// frozen 1RM back, see `OneRepMax.removeChangePoint`.
    private func delete(_ change: OneRepMax.OneRepMaxChange) {
        OneRepMax.removeChangePoint(
            for: exercise.id, at: change.date,
            snapshots: snapshots, context: modelContext,
            blocks: allBlocks.filter { $0.profile?.id == profile?.id }
        )
        pendingDeletion = nil
    }
}

// MARK: - Add / edit sheet

/// Collects a 1RM value plus its effective date (default today; earlier dates backfill). Used both
/// to add a new entry and — pre-filled via `initialKilograms`/`initialDate` — to edit an existing
/// change-point. The value is set with the same `ValueStepCell` as training mode — chevrons/drag
/// step it on the loadable-weight grid, and (issue #355) a tap opens the inline decimal keypad
/// (`opensKeypadOnTap`) for typing an exact value directly instead of stepping to it.
private struct OneRepMaxEntrySheet: View {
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
                            kilograms = max(0, (prefs.unit.toKg(value) * 100).rounded() / 100)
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
                Text("Applies from this date; past trainings keep the value that was valid then.")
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
