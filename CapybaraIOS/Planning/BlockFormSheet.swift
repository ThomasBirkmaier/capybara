import SwiftUI
import SwiftData
import CapybaraTraining

/// Create or edit a training block (issue #516): name, start, training days, weeks, progression
/// per week and deload. Creating seeds week "W1" with one empty day per weekday
/// (`BlockPlanner.createBlock`); the athlete plans W1 and then creates the other weeks from it.
/// Editing always changes the name, and — while only W1 exists — also the schedule and the
/// recipe, which reschedules W1's days. Once the weeks exist, each week is edited on its own.
struct BlockFormSheet: View {
    /// nil = create.
    let block: TrainingBlock?
    /// Issue #412: create a new block that repeats this closed one ("Repeat block").
    var repeating: TrainingBlock?
    /// Issue #579: the profile a new block is created for; nil = the athlete's own. Editing or
    /// repeating a block always stays with that block's profile.
    var profileID: UUID?
    /// Called with the created block so the caller can navigate into it (create mode only).
    let onCreate: (TrainingBlock) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [AthleteProfile]
    @Query private var allPhysiology: [StrengthSnapshot]

    @State private var name = ""
    @State private var startDate = TrainingWeekdaySchedule.mondayOfWeek(for: Date())
    @State private var weekdays = Set(TrainingWeekdaySchedule.defaultWeekdays)
    @State private var recipe = BlockRecipe()
    @State private var loaded = false
    @State private var showRemovalConfirmation = false

    private var profile: AthleteProfile? {
        if let owner = block?.profile ?? repeating?.profile { return owner }
        return profiles.profile(id: profileID)
    }

    /// The block's profile's 1RM snapshots, used to freeze the new block's planned maxes at
    /// creation — no `@Query` predicate on the optional relationship (see CLAUDE.md).
    private var snapshots: [StrengthSnapshot] {
        allPhysiology.filter { $0.profile?.id == profile?.id }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && (block != nil || (profile != nil && !weekdays.isEmpty))
    }

    /// True while the block's schedule (start date + default weekdays) is still editable here:
    /// always when creating, and in edit mode only while the block has nothing beyond its root
    /// cycle — see `BlockPlanner.canRescheduleRootCycle`.
    private var canEditSchedule: Bool {
        block.map { BlockPlanner.canRescheduleRootCycle($0) } ?? true
    }

    /// Repeating a block whose weeks were each planned on their own copies them all as they
    /// were: there is no rule to fill in.
    private var copiesEveryWeek: Bool {
        repeating.map { BlockRepeater.mode(of: $0) == .everyWeek } ?? false
    }

    private var title: String {
        if block != nil { return String(localized: "Edit block") }
        return repeating == nil ? String(localized: "New block") : String(localized: "Repeat block")
    }

    /// Blocks begin on Mondays — any picked date snaps to that week's Monday on write, so the
    /// graphical calendar stays free-form while the stored value is always Monday-anchored.
    private var startDateBinding: Binding<Date> {
        Binding(
            get: { startDate },
            set: { startDate = TrainingWeekdaySchedule.mondayOfWeek(for: $0) }
        )
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Name") {
                    TextField("e.g. Hypertrophy 1", text: $name)
                }
                if canEditSchedule {
                    Section {
                        CapyDatePicker("Start date", selection: startDateBinding)
                    }
                }
                Section {
                    WeekdayPickerRow(selection: $weekdays)
                        .disabled(!canEditSchedule || copiesEveryWeek)
                        .opacity(canEditSchedule && !copiesEveryWeek ? 1 : 0.4)
                } header: {
                    Text("Training days")
                } footer: {
                    if copiesEveryWeek {
                        Text("The weeks are copied on their own weekdays.")
                    } else if !canEditSchedule {
                        Text(
                            """
                            The weeks are already created, so the schedule is fixed. \
                            Delete the later weeks to change the training days.
                            """
                        )
                    } else {
                        Text("\(weekdays.count) sessions per week, on these weekdays.")
                    }
                }
                if let repeating {
                    repeatSection(repeating)
                }
                if canEditSchedule && !copiesEveryWeek {
                    BlockRecipeSections(recipe: $recipe)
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
                    Button(block == nil ? String(localized: "Create") : String(localized: "Save")) {
                        save()
                    }
                    .disabled(!canSave)
                }
            }
            .onAppear(perform: loadOnce)
            .confirmationDialog(
                "Remove a planned training day?",
                isPresented: $showRemovalConfirmation,
                titleVisibility: .visible
            ) {
                Button("Save anyway", role: .destructive) { performSave() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    """
                    A training day with planned exercises (and any logged sets) no longer fits \
                    the new schedule and will be removed.
                    """
                )
            }
        }
    }

    /// What "Repeat block" takes over (issue #412).
    private func repeatSection(_ source: TrainingBlock) -> some View {
        Section {
            Label {
                Text(repeatSummary(source))
            } icon: {
                Image(systemName: "arrow.clockwise")
            }
            .font(.capyLabel)
        } footer: {
            Text(
                """
                Main lifts keep their RPE and follow your current 1RMs. Other exercises start from \
                the weight you last reached. “\(source.name)” stays as it is.
                """
            )
        }
    }

    private func repeatSummary(_ source: TrainingBlock) -> String {
        let weeks = source.sortedCycles.count
        if copiesEveryWeek {
            return String(localized: "All \(weeks) weeks of “\(source.name)” are copied as they were planned.")
        }
        return String(localized: "Week 1 of “\(source.name)” is copied, the other weeks are created from it.")
    }

    private func loadOnce() {
        guard !loaded else { return }
        loaded = true
        if let repeating {
            let prefill = BlockRepeater.prefill(for: repeating)
            name = prefill.name
            startDate = TrainingWeekdaySchedule.mondayOfWeek(
                for: Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()
            )
            weekdays = Set(prefill.weekdays)
            recipe = BlockRecipe(prefill: prefill)
            return
        }
        guard let block else { return }
        name = block.name
        startDate = block.startDate
        weekdays = Set(block.defaultTrainingWeekdays)
        if let root = block.sortedCycles.first {
            recipe = BlockRecipe(root: root)
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        if let block {
            if BlockPlanner.canRescheduleRootCycle(block)
                && BlockPlanner.rescheduleWouldDiscardPlannedContent(of: block, weekdays: Array(weekdays)) {
                showRemovalConfirmation = true
            } else {
                performSave()
            }
        } else if profile != nil {
            performSave()
        }
    }

    private func performSave() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        if let block {
            block.name = trimmed
            if BlockPlanner.canRescheduleRootCycle(block) {
                if let root = block.sortedCycles.first {
                    recipe.apply(to: root)
                }
                BlockPlanner.rescheduleRootCycle(
                    of: block, weekdays: Array(weekdays), startDate: startDate, context: modelContext
                )
            } else {
                modelContext.saveChanges()
            }
        } else if let profile {
            let spec = BlockPlanner.NewBlockSpec(
                name: trimmed, startDate: startDate,
                weekdays: Array(weekdays), iterations: recipe.weeks,
                mainProgression: recipe.mainType, mainConfig: recipe.mainConfig,
                accessoryProgression: recipe.accessoryType, accessoryConfig: recipe.accessoryConfig,
                deload: recipe.deloadPlan
            )
            let created = if let repeating {
                BlockRepeater.repeatBlock(
                    repeating, spec: spec, profile: profile, context: modelContext, snapshots: snapshots
                )
            } else {
                BlockPlanner.createBlock(spec, profile: profile, context: modelContext, snapshots: snapshots)
            }
            onCreate(created)
        }
        dismiss()
    }
}

/// Capsule toggles Mon–Sun (calendar weekday values, locale-aware labels).
struct WeekdayPickerRow: View {
    @Binding var selection: Set<Int>

    /// Monday-first calendar weekday values.
    private static let order = [2, 3, 4, 5, 6, 7, 1]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Self.order, id: \.self) { weekday in
                let isOn = selection.contains(weekday)
                Button {
                    if isOn {
                        // Keep at least one training day: the last selected weekday can't be
                        // removed, so a block always has a schedule.
                        if selection.count > 1 { selection.remove(weekday) }
                    } else {
                        selection.insert(weekday)
                    }
                } label: {
                    Text(label(for: weekday))
                        .font(.capyCaption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, CapyTheme.space8)
                        .capyChipBackground(isSelected: isOn)
                        .foregroundStyle(isOn ? CapyTheme.accentText : CapyTheme.ink)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, CapyTheme.space4)
    }

    private func label(for weekday: Int) -> String {
        let symbols = Calendar.current.veryShortWeekdaySymbols
        guard symbols.indices.contains(weekday - 1) else { return "?" }
        return symbols[weekday - 1]
    }
}
