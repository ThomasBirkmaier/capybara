import SwiftUI
import SwiftData
import CapybaraTraining

/// A trained strength session on one page (issues #513, #1030), headed like every day page
/// (`DayPageHeader`, issue #1032) and built like the ride overview
/// (`RiddenRidePage`): for a finished day the result in one sentence, four tiles (duration, plan
/// completion, hard sets, records) and the new bests, then the time chips and every exercise in the
/// same card as the planned day (`SetTableCard`), a main lift with its estimated 1RM against the
/// last time and the RPE of its first working set and its last set in the card's foot. Shown by
/// `TrainingSessionScreen` for every read-only day: right after "Finish", when a finished session
/// is opened later, and for every session History opens. All figures come from
/// `StrengthSessionSummary`; the share actions sit in the screen's one share menu
/// (`trainingShareMenu`).
struct StrengthSessionOverview: View {
    let day: TrainingDay
    /// The weight range planned for a set, to tell whether a done set departed from its plan.
    /// Reopen sits in the screen's ⋯ menu (issue #1095).
    let suggestion: (PlannedExercise, LoggedSet) -> WeightSuggestion.Range?
    /// Issue #1092: the session was finished on this screen just now, so the check draws itself
    /// and the cards come up one after the other, once; opened later, the page stands as it is
    /// (design language §8).
    var playsEntrance = false

    @Query private var allPhysiology: [StrengthSnapshot]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The session's curves (issue #734), learned from the days before this one.
    @Environment(\.loadCurves) private var loadCurves
    var prefs = WeightUnitPreference()

    @State private var summary: StrengthSessionSummary.Summary?
    @State private var shown = false
    @State private var checkShown = false
    /// The cards stand unless the entrance plays.
    private var isShown: Bool { shown || !playsEntrance }

    private var snapshots: [StrengthSnapshot] {
        let profileID = day.cycle?.block?.profile?.id
        return allPhysiology.filter { $0.profile?.id == profileID }
    }

    private var text: StrengthSummaryText { StrengthSummaryText(unit: prefs.unit) }

    private var isFinished: Bool { day.status == .completed }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                header
                if isFinished, let summary {
                    HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                        finishMark
                        Text(text.headline(summary.headline))
                            .font(.capyRowTitle)
                            .foregroundStyle(CapyTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .overviewAppear(0, isShown, reduceMotion)
                    tiles(summary).overviewAppear(1, isShown, reduceMotion)
                    if !summary.records.isEmpty {
                        recordsCard(summary.records).overviewAppear(2, isShown, reduceMotion)
                    }
                }
                // The tiles carry the duration of a finished day; History's other days keep it here.
                SessionStatsStrip(day: day, showsDuration: !isFinished)
                exerciseCards
                // Issue #521: the block's last session leads to its review.
                BlockEndCard(day: day)
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .onAppear {
            refresh()
            if reduceMotion || !playsEntrance {
                shown = true
                checkShown = true
            } else {
                withAnimation(CapyTheme.Motion.move) { shown = true }
                withAnimation(CapyTheme.Motion.move.delay(0.1)) { checkShown = true }
            }
        }
        // A reopen and a new finish change the figures; nothing else on a completed day does.
        .onChange(of: day.durationSeconds) { refresh() }
        .onChange(of: day.status) { refresh() }
    }

    // MARK: - Header (issue #1032)

    /// Issue #1092: the finished session's check beside its result. Right after "Finish" it draws
    /// itself, once; opened later it stands (design language §7, §8).
    private var finishMark: some View {
        ZStack {
            if checkShown || !playsEntrance {
                Image(systemName: "checkmark.circle.fill")
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.accentText)
                    .transition(.symbolEffect(.drawOn))
            }
        }
        .frame(width: 20)
        .accessibilityHidden(true)
    }

    /// The head every day page shares; Reopen is in the screen's ⋯ menu (issue #1095), as on a ride.
    private var header: some View {
        DayPageHeader(
            date: day.date, kind: String(localized: "Strength"), week: day.cycle?.name,
            title: DayHeading.strengthName(of: day).text,
            chips: DayHeading.trainedFigures(of: day).chips(unit: prefs.unit)
        )
    }

    private func refresh() {
        guard isFinished else { summary = nil; return }
        summary = StrengthSessionSummary.summary(
            of: day, allMetrics: allMetrics, snapshots: snapshots,
            increment: prefs.effectiveStepKg, oneRMIncrement: prefs.oneRMIncrementKg,
            curves: loadCurves
        )
    }

    // MARK: - Exercises (issue #1030)

    /// Every exercise of the day in its order, skipped ones included; a main lift's figures go
    /// into the foot of its first card only (an exercise planned twice is one lift).
    private var exerciseCards: some View {
        let lifts = summary?.mainLifts ?? []
        var claimed = Set<UUID>()
        var footed: [UUID: StrengthSessionSummary.MainLift] = [:]
        for slot in day.sortedExercises {
            guard let id = slot.effectiveExercise?.id, !claimed.contains(id),
                  let lift = lifts.first(where: { $0.id == id }) else { continue }
            claimed.insert(id)
            footed[slot.id] = lift
        }
        return ForEach(day.sortedExercises) { slot in
            exerciseCard(slot, lift: footed[slot.id])
        }
    }

    private func exerciseCard(_ slot: PlannedExercise, lift: StrengthSessionSummary.MainLift?) -> some View {
        let content = SetTableContent(exercise: slot, unit: prefs.unit)
        let table = content.doneTable { suggestion(slot, $0) }
        return SetTableCard(
            name: content.name, accent: content.accent, shortForm: content.doneShortForm,
            columns: content.columns, rows: table.rows,
            tags: content.tags, isDimmed: content.isSkipped, sharedPlanNote: table.sharedPlanNote
        ) {
            if let lift { liftFoot(lift) }
        }
    }

    /// "e1RM 104.5 kg +2.5 kg · RPE 6 → 7 · vs. plan +0.5", in one quiet line under the sets.
    private func liftFoot(_ lift: StrengthSessionSummary.MainLift) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            Rectangle()
                .fill(CapyTheme.separator)
                .frame(height: CapyTheme.hairlineWidth)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: CapyTheme.space12) { liftFigures(lift) }
                VStack(alignment: .leading, spacing: CapyTheme.space4) { liftFigures(lift) }
            }
            .font(.capyCaption)
            .foregroundStyle(CapyTheme.muted)
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func liftFigures(_ lift: StrengthSessionSummary.MainLift) -> some View {
        HStack(spacing: CapyTheme.space4) {
            Text("e1RM")
            figure(lift.estimatedOneRM.map { text.weight(text.roundedToTenth($0)) } ?? "—")
            if let change = lift.oneRMChange {
                let rounded = text.roundedChange(change)
                // Green when up, caution when down, as the e1RM tile showed it.
                let tint: Color = rounded == 0
                    ? CapyTheme.muted
                    : rounded > 0 ? CapyTheme.success : CapyTheme.cautionText
                Text(verbatim: text.signedWeight(change))
                    .monospacedDigit()
                    .foregroundStyle(tint)
            }
            if lift.estimatedOneRM == nil {
                CapyInfoButton(
                    "About the e1RM",
                    lines: "Estimated only from sets at RPE 7 or higher with up to 8 reps."
                )
            }
        }
        .accessibilityElement(children: .contain)
        if lift.firstWorkingSetRPE != nil || lift.lastSetRPE != nil {
            let first = rpeText(lift.firstWorkingSetRPE)
            let last = rpeText(lift.lastSetRPE)
            HStack(spacing: CapyTheme.space4) {
                Text("RPE")
                figure("\(first) → \(last)")
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("RPE first set \(first), last set \(last)"))
        }
        if let deviation = lift.rpeDeviation {
            HStack(spacing: CapyTheme.space4) {
                Text("vs. plan")
                figure(IOSFormat.signedRPEPoints(deviation))
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func rpeText(_ value: Double?) -> String {
        value.map { IOSFormat.rpe($0) } ?? "—"
    }

    private func figure(_ value: String) -> some View {
        Text(verbatim: value)
            .monospacedDigit()
            .fontWeight(.semibold)
            .foregroundStyle(CapyTheme.ink)
    }

    // MARK: - Sections

    private func overline(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .capySubhead()
            .foregroundStyle(CapyTheme.muted)
    }

    private func tiles(_ summary: StrengthSessionSummary.Summary) -> some View {
        CapyCard {
            CapyTileRow {
                // Issue #1095: no "Duration –" tile for a day without a time.
                if let duration = summary.durationSeconds {
                    CapyFigure(title: String(localized: "Duration"), value: IOSFormat.stopwatch(duration))
                }
                CapyFigure(
                    title: String(localized: "Plan"),
                    value: summary.planCompletion.map { IOSFormat.wholePercent($0) } ?? "—"
                )
                CapyFigure(title: CountCaption.hardSets(summary.hardSets), value: "\(summary.hardSets)")
                CapyFigure(title: CountCaption.records(summary.records.count), value: "\(summary.records.count)")
            }
        }
    }

    private func recordsCard(_ records: [StrengthSessionSummary.Record]) -> some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                overline("New bests")
                ForEach(records) { record in
                    HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                        // A record is the app's one green (design language §2.3).
                        Image(systemName: "star.fill")
                            .font(.capyCaption)
                            .foregroundStyle(CapyTheme.success)
                        Text(record.name)
                            .font(.capyLabel)
                            .foregroundStyle(CapyTheme.ink)
                        Spacer(minLength: CapyTheme.space8)
                        Text(text.record(record.kind))
                            .font(.capyCaption)
                            .foregroundStyle(CapyTheme.muted)
                            .multilineTextAlignment(.trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

// MARK: - Text

/// The overview's wording, kept apart from the view like `RideSummaryText`.
struct StrengthSummaryText {
    let unit: UnitSystem

    /// "Squat 3 × 5 @ 140 kg, e1RM +2.5 kg, all sets as planned."
    func headline(_ headline: StrengthSessionSummary.Headline) -> String {
        var parts: [String] = []
        if let lead = headline.lead {
            parts.append("\(lead.name) \(topSet(lead))")
        }
        if let change = headline.oneRMChange {
            parts.append(String(localized: "e1RM \(signedWeight(change))"))
        }
        switch headline.plan {
        case .allSetsFull:
            parts.append(String(localized: "all sets as planned"))
        case let .setsFull(full, compared):
            parts.append(String(localized: "\(full) of \(compared) sets with full reps"))
        case nil:
            break
        }
        guard !parts.isEmpty else { return String(localized: "Session saved.") }
        let sentence = parts.joined(separator: ", ") + "."
        return sentence.prefix(1).uppercased() + sentence.dropFirst()
    }

    /// "3 × 5 @ 140 kg"
    func topSet(_ topSet: StrengthSessionSummary.TopSet) -> String {
        "\(topSet.sets) × \(topSet.reps) @ \(weight(topSet.weight))"
    }

    func record(_ kind: StrengthSessionSummary.RecordKind) -> String {
        switch kind {
        case let .estimatedOneRM(value):
            guard let value else { return String(localized: "New 1RM") }
            return String(localized: "New 1RM, e1RM \(weight(value))")
        case let .heaviestWeight(kilograms, reps):
            return String(localized: "Heaviest set: \(weight(kilograms)) × \(reps)")
        }
    }

    /// "140 kg"
    func weight(_ kilograms: Double) -> String {
        IOSFormat.weight(kilograms, unit: unit) + " " + unit.unitLabel
    }

    /// A kilogram value whose display-unit reading is rounded to a tenth, back in kilograms.
    func roundedToTenth(_ kilograms: Double) -> Double {
        unit.toKg((unit.fromKg(kilograms) * 10).rounded() / 10)
    }

    /// The change in the display unit, rounded to a tenth.
    func roundedChange(_ kilograms: Double) -> Double {
        (unit.fromKg(kilograms) * 10).rounded() / 10
    }

    /// "+2.5 kg", "−1 kg", "±0 kg"
    func signedWeight(_ kilograms: Double) -> String {
        let change = roundedChange(kilograms)
        let magnitude = IOSFormat.weight(abs(change)) + " " + unit.unitLabel
        if change > 0 { return "+" + magnitude }
        if change < 0 { return "\u{2212}" + magnitude }
        return "±" + magnitude
    }
}

private extension View {
    /// Issue #1092: the cards rise one after the other with the one spring, only on the entrance,
    /// as on the ride overview.
    func overviewAppear(_ index: Int, _ shown: Bool, _ reduceMotion: Bool) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 12)
            .animation(reduceMotion ? nil : CapyTheme.Motion.move.delay(Double(index) * 0.06), value: shown)
    }
}
