import SwiftUI
import CapybaraTraining

/// Issue #516: what the block form sets up for "Create weeks" — the number of weeks, the
/// progression per week (main lifts and other exercises separately) and the deload.
struct BlockRecipe: Equatable {
    var weeks = 4
    var mainType: ProgressionType = .none
    var mainConfig = ProgressionConfig()
    var accessoryType: ProgressionType = .none
    var accessoryConfig = ProgressionConfig()
    var deloadWeeks: Set<Int> = []
    var deloadRule = DeloadRule.standard

    init() {}

    /// The recipe stored on a block's first week.
    init(root: TrainingCycle) {
        weeks = min(max(root.iterations, BlockWeeks.weeksRange.lowerBound), BlockWeeks.weeksRange.upperBound)
        mainType = root.progressionType
        mainConfig = Self.seeded(root.progressionConfig, type: mainType, isMain: true)
        accessoryType = root.accessoryProgressionType
        accessoryConfig = Self.seeded(root.accessoryProgressionConfig, type: accessoryType, isMain: false)
        if let plan = root.deloadPlan {
            deloadWeeks = Set(plan.weeks)
            deloadRule = plan.rule
        }
    }

    /// "Repeat block" (issue #412): the earlier block's weeks, rule and deload.
    init(prefill: BlockRepeater.Prefill) {
        weeks = prefill.weeks
        mainType = prefill.mainProgression
        mainConfig = Self.seeded(prefill.mainConfig, type: mainType, isMain: true)
        accessoryType = prefill.accessoryProgression
        accessoryConfig = Self.seeded(prefill.accessoryConfig, type: accessoryType, isMain: false)
        if let plan = prefill.deload {
            deloadWeeks = Set(plan.weeks)
            deloadRule = plan.rule
        }
    }

    /// A progression never sits at a step of zero (or, for main lifts, a lighter one) that does
    /// nothing: it starts at +0.5 RPE, +2.5 kg, +1 set or +1 rep. Also fixes up a cycle saved by
    /// the former cycle settings with such a step.
    static func seeded(_ config: ProgressionConfig, type: ProgressionType, isMain: Bool) -> ProgressionConfig {
        var config = config
        switch type {
        case .none:
            break
        case .moreWeight:
            if isMain, config.rirDelta >= 0 { config.rirDelta = -0.5 }
            if !isMain, config.weightDeltaAbsolute <= 0 { config.weightDeltaAbsolute = 2.5 }
        case .moreSets:
            if config.setsDelta <= 0 { config.setsDelta = 1 }
        case .moreReps:
            if config.repsDelta <= 0 { config.repsDelta = 1 }
        }
        return config
    }

    /// The deload weeks within the block (a week past the end is kept, it just doesn't apply).
    var visibleDeloadWeeks: Set<Int> {
        deloadWeeks.filter { $0 >= 2 && $0 <= weeks }
    }

    /// The deload plan; nil while no deload was ever set up. Weeks past the end and the rule are
    /// kept, so shortening the block and making it longer again doesn't lose them.
    var deloadPlan: DeloadPlan? {
        if deloadWeeks.isEmpty && deloadRule == .standard { return nil }
        return DeloadPlan(weeks: Array(deloadWeeks), rule: deloadRule)
    }

    /// Writes the recipe onto a block's first week (edit mode, before the weeks exist).
    func apply(to root: TrainingCycle) {
        root.iterations = weeks
        root.progressionType = mainType
        root.progressionConfig = mainConfig
        root.accessoryProgressionType = accessoryType
        root.accessoryProgressionConfig = accessoryConfig
        root.deloadPlan = deloadPlan
    }
}

/// The form sections for a `BlockRecipe`: weeks, progression per exercise class, deload.
struct BlockRecipeSections: View {
    @Binding var recipe: BlockRecipe
    var prefs = WeightUnitPreference()

    /// Which exercise class a progression section configures — decides which "more weight"
    /// step is offered (RPE for main lifts, kg for the others).
    private enum Role {
        case mainLifts, accessories
    }

    var body: some View {
        Section {
            Stepper(value: $recipe.weeks, in: BlockWeeks.weeksRange) {
                LabeledContent("Weeks") {
                    Text(verbatim: "\(recipe.weeks)")
                        .monospacedDigit()
                }
            }
        } footer: {
            Text("Plan week 1, then create the other weeks from it in one go. Every week stays editable.")
        }
        progressionSection(
            header: "Progression: Main lifts", role: .mainLifts,
            type: $recipe.mainType, config: $recipe.mainConfig
        )
        progressionSection(
            header: "Progression: Other exercises", role: .accessories,
            type: $recipe.accessoryType, config: $recipe.accessoryConfig
        )
        deloadSection
    }

    // MARK: - Progression

    @ViewBuilder
    private func progressionSection(
        header: LocalizedStringKey, role: Role,
        type: Binding<ProgressionType>, config: Binding<ProgressionConfig>
    ) -> some View {
        Section {
            Picker("Each week", selection: seededType(type, config: config, role: role)) {
                Text("Same as week 1").tag(ProgressionType.none)
                switch role {
                case .mainLifts: Text("Higher RPE").tag(ProgressionType.moreWeight)
                case .accessories: Text("More weight").tag(ProgressionType.moreWeight)
                }
                Text("More sets").tag(ProgressionType.moreSets)
                Text("More reps").tag(ProgressionType.moreReps)
            }
            stepper(role: role, type: type.wrappedValue, config: config)
        } header: {
            Text(header)
        } footer: {
            if let summary = summary(role: role, type: type.wrappedValue, config: config.wrappedValue) {
                Text(summary)
            }
        }
    }

    @ViewBuilder
    private func stepper(role: Role, type: ProgressionType, config: Binding<ProgressionConfig>) -> some View {
        switch type {
        case .none:
            EmptyView()
        case .moreWeight:
            switch role {
            case .mainLifts:
                Stepper(value: rpeStepBinding(config), in: 0.5...2, step: 0.5) {
                    LabeledContent("RPE per week") {
                        Text(verbatim: "+\(IOSFormat.rpe(-config.wrappedValue.rirDelta))")
                            .monospacedDigit()
                    }
                }
            case .accessories:
                Stepper(
                    value: weightDeltaBinding(config),
                    in: prefs.unit.fromKg(0.5)...prefs.unit.fromKg(20), step: prefs.unit.fromKg(0.5)
                ) {
                    LabeledContent(String(localized: "\(prefs.unit.unitLabel) per week")) {
                        let value = IOSFormat.weight(config.wrappedValue.weightDeltaAbsolute, unit: prefs.unit)
                        Text(verbatim: "+\(value) \(prefs.unit.unitLabel)")
                            .monospacedDigit()
                    }
                }
            }
        case .moreSets:
            Stepper(value: config.setsDelta, in: 1...5) {
                LabeledContent("Sets per week") {
                    Text(verbatim: "+\(config.wrappedValue.setsDelta)")
                        .monospacedDigit()
                }
            }
        case .moreReps:
            Stepper(value: config.repsDelta, in: 1...10) {
                LabeledContent("Reps per week") {
                    Text(verbatim: "+\(config.wrappedValue.repsDelta)")
                        .monospacedDigit()
                }
            }
        }
    }

    /// Picking a progression starts it at a sensible step (+0.5 RPE, +2.5 kg, +1 set, +1 rep), so
    /// it never sits at a step of zero that does nothing.
    private func seededType(
        _ type: Binding<ProgressionType>, config: Binding<ProgressionConfig>, role: Role
    ) -> Binding<ProgressionType> {
        Binding(
            get: { type.wrappedValue },
            set: { newType in
                type.wrappedValue = newType
                config.wrappedValue = BlockRecipe.seeded(
                    config.wrappedValue, type: newType, isMain: role == .mainLifts
                )
            }
        )
    }

    /// The progression in plain words, e.g. "+0.5 RPE per week".
    private func summary(role: Role, type: ProgressionType, config: ProgressionConfig) -> String? {
        switch type {
        case .none:
            return String(localized: "Every week repeats week 1.")
        case .moreWeight:
            switch role {
            case .mainLifts:
                let step = IOSFormat.rpe(-config.rirDelta)
                return String(localized: "+\(step) RPE per week, so the weight from the 1RM rises.")
            case .accessories:
                let value = IOSFormat.weight(config.weightDeltaAbsolute, unit: prefs.unit)
                return String(localized: "+\(value) \(prefs.unit.unitLabel) per week on the planned weight.")
            }
        case .moreSets:
            return String(localized: "+\(config.setsDelta) sets per week.")
        case .moreReps:
            return String(localized: "+\(config.repsDelta) reps per week.")
        }
    }

    /// The form shows the RPE step as a positive "+0.5"; stored as a negative RIR delta (lower RIR
    /// = higher RPE, see `ProgressionConfig.rirDelta`).
    private func rpeStepBinding(_ config: Binding<ProgressionConfig>) -> Binding<Double> {
        Binding(
            get: { min(max(-config.wrappedValue.rirDelta, 0.5), 2) },
            set: { config.wrappedValue.rirDelta = -$0 }
        )
    }

    /// Displays/edits `weightDeltaAbsolute` (stored kg) in the active unit, on the 0.5 kg grid.
    private func weightDeltaBinding(_ config: Binding<ProgressionConfig>) -> Binding<Double> {
        Binding(
            get: { prefs.unit.fromKg(max(config.wrappedValue.weightDeltaAbsolute, 0.5)) },
            set: { config.wrappedValue.weightDeltaAbsolute = prefs.unit.toKg(max(0, $0)) }
        )
    }

    // MARK: - Deload

    private var hasDeload: Binding<Bool> {
        Binding(
            get: { !recipe.visibleDeloadWeeks.isEmpty },
            set: { isOn in
                recipe.deloadWeeks = isOn ? [max(2, recipe.weeks)] : []
            }
        )
    }

    @ViewBuilder
    private var deloadSection: some View {
        Section {
            Toggle("Deload", isOn: hasDeload)
                .disabled(recipe.weeks < 2)
            if !recipe.visibleDeloadWeeks.isEmpty {
                DeloadWeekPicker(weeks: recipe.weeks, selection: $recipe.deloadWeeks)
                Stepper(value: $recipe.deloadRule.setsPercent, in: DeloadRule.setsPercentRange, step: 10) {
                    LabeledContent("Sets") {
                        Text(verbatim: "−\(recipe.deloadRule.setsPercent) %")
                            .monospacedDigit()
                    }
                }
                Stepper(value: $recipe.deloadRule.weightPercent, in: DeloadRule.weightPercentRange, step: 5) {
                    LabeledContent("Planned weight") {
                        Text(verbatim: "−\(recipe.deloadRule.weightPercent) %")
                            .monospacedDigit()
                    }
                }
                Stepper(value: $recipe.deloadRule.rpeDrop, in: DeloadRule.rpeDropRange, step: 0.5) {
                    LabeledContent("RPE") {
                        Text(verbatim: "−\(IOSFormat.rpe(recipe.deloadRule.rpeDrop))")
                            .monospacedDigit()
                    }
                }
            }
        } header: {
            Text("Deload")
        } footer: {
            if recipe.visibleDeloadWeeks.isEmpty {
                Text("A lighter week to recover, e.g. the last week of the block.")
            } else {
                Text(
                    """
                    The deload week keeps the progression reached so far and makes it lighter. \
                    Main lifts get lighter through the lower RPE. The week after carries on with the progression.
                    """
                )
            }
        }
    }
}

/// Week chips 2…n; at least one stays selected while the deload is on.
private struct DeloadWeekPicker: View {
    let weeks: Int
    @Binding var selection: Set<Int>

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(2...max(2, weeks)), id: \.self) { week in
                    let isOn = selection.contains(week)
                    Button {
                        if isOn {
                            if selection.filter({ $0 <= weeks }).count > 1 { selection.remove(week) }
                        } else {
                            selection.insert(week)
                        }
                    } label: {
                        Text(verbatim: "W\(week)")
                            .font(.capyCaption.weight(.semibold))
                            .padding(.horizontal, CapyTheme.space12)
                            .padding(.vertical, CapyTheme.space8)
                            .capyChipBackground(isSelected: isOn)
                            .foregroundStyle(isOn ? CapyTheme.accentText : CapyTheme.ink)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Week \(week)"))
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.vertical, CapyTheme.space4)
        }
    }
}
