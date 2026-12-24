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
    @Environment(CalendarSync.self) private var calendarSync
    @Query private var profiles: [AthleteProfile]
    @Query private var allPhysiology: [StrengthSnapshot]
    @Query private var blocks: [TrainingBlock]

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
    /// cycle and no strength day of it is trained — see `BlockPlanner.canChangeSchedule`.
    private var canEditSchedule: Bool {
        block.map { BlockPlanner.canChangeSchedule($0) } ?? true
    }

    /// The rule for the later weeks, editable until they exist, also once week 1 is trained.
    private var canEditRecipe: Bool {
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
                        .capyListRow()
                }
                if canEditSchedule {
                    Section {
                        CapyDatePicker("Start date", selection: startDateBinding)
                            .capyListRow()
                    }
                }
                Section {
                    WeekdayPickerRow(selection: $weekdays)
                        .disabled(!canEditSchedule || copiesEveryWeek)
                        .opacity(canEditSchedule && !copiesEveryWeek ? 1 : 0.4)
                        .capyListRow()
                } header: {
                    Text("Training days")
                } footer: {
                    if copiesEveryWeek {
                        Text("The weeks are copied on their own weekdays.")
                    } else if !canEditSchedule && canEditRecipe {
                        Text("Week 1 is already trained in part, so its days stay as they are.")
                    } else if !canEditSchedule {
                        Text(
                            """
                            The weeks are already created, so the schedule is fixed. \
                            Delete the later weeks to change the training days.
                            """
                        )
                    }
                }
                if let repeating {
                    repeatSection(repeating)
                }
                if canEditRecipe && !copiesEveryWeek {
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
                    // Issue #1098: asked at Save, which asked it.
                    .confirmationDialog(
                        "Remove a planned session?",
                        isPresented: $showRemovalConfirmation,
                        titleVisibility: .visible
                    ) {
                        Button("Save anyway", role: .destructive) { performSave() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("A session with planned exercises no longer fits the new schedule and goes.")
                    }
                }
            }
            .onAppear(perform: loadOnce)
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
            .capyListRow()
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
            return weeks == 1
                ? String(localized: "The week of “\(source.name)” is copied as it was planned.")
                : String(localized: "All \(weeks) weeks of “\(source.name)” are copied as they were planned.")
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
        guard let block else {
            // Issue #1099: a name to start from, so "Create" works without the keyboard.
            let profileID = profile?.id
            name = BlockPlanner.suggestedName(
                existing: blocks.filter { $0.profile?.id == profileID }.map(\.name)
            )
            return
        }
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
            if BlockPlanner.rescheduleWouldDiscardPlannedContent(
                of: block, weekdays: Array(weekdays), startDate: startDate
            ) {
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
            if canEditRecipe, let root = block.sortedCycles.first {
                recipe.apply(to: root)
            }
            // Only a changed schedule moves days, and never trained ones (issue #1114).
            BlockPlanner.rescheduleRootCycle(
                of: block, weekdays: Array(weekdays), startDate: startDate, context: modelContext
            ).forEach { calendarSync.removeEvent(identifier: $0) }
            modelContext.saveChanges()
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
                .buttonStyle(.capyPress)
                // Review S11: the letters alone (two T, two S) can't be told apart by ear.
                .accessibilityLabel(Text(verbatim: name(for: weekday)))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(.vertical, CapyTheme.space4)
    }

    private func label(for weekday: Int) -> String {
        let symbols = Calendar.current.veryShortWeekdaySymbols
        guard symbols.indices.contains(weekday - 1) else { return "?" }
        return symbols[weekday - 1]
    }

    private func name(for weekday: Int) -> String {
        let symbols = Calendar.current.weekdaySymbols
        guard symbols.indices.contains(weekday - 1) else { return label(for: weekday) }
        return symbols[weekday - 1]
    }
}
