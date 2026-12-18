import SwiftUI
import SwiftData
import CapybaraTraining

/// The overview of a finished strength session (issue #513), built like the ride overview
/// (`RiddenRidePage`): the result in one sentence, four tiles (duration, plan completion, hard sets,
/// records), the session's new bests and one card per main lift with its estimated 1RM against
/// the last time and the RPE of its first working set and its last set. Shown by
/// `TrainingSessionScreen` for a completed day, right after "Finish" and when the session is
/// opened later. All figures come from `StrengthSessionSummary`; the share actions sit in the
/// screen's one share menu (`trainingShareMenu`).
struct StrengthSessionOverview: View {
    let day: TrainingDay
    let onShowSets: () -> Void
    let onDone: () -> Void

    @Query private var allPhysiology: [StrengthSnapshot]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The session's curves (issue #734), learned from the days before this one.
    @Environment(\.loadCurves) private var loadCurves
    var prefs = WeightUnitPreference()

    @State private var summary: StrengthSessionSummary.Summary?
    @State private var shown = false

    private var snapshots: [StrengthSnapshot] {
        let profileID = day.cycle?.block?.profile?.id
        return allPhysiology.filter { $0.profile?.id == profileID }
    }

    private var text: StrengthSummaryText { StrengthSummaryText(unit: prefs.unit) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                if let summary {
                    Text(text.headline(summary.headline))
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .overviewAppear(0, shown, reduceMotion)
                    tiles(summary).overviewAppear(1, shown, reduceMotion)
                    if !summary.records.isEmpty {
                        recordsCard(summary.records).overviewAppear(2, shown, reduceMotion)
                    }
                    ForEach(Array(summary.mainLifts.enumerated()), id: \.element.id) { index, lift in
                        mainLiftCard(lift).overviewAppear(3 + index, shown, reduceMotion)
                    }
                }
                // Issue #521: the block's last session leads to its review.
                BlockEndCard(day: day)
                buttons
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .onAppear {
            refresh()
            if reduceMotion {
                shown = true
            } else {
                withAnimation(.easeOut(duration: 0.4)) { shown = true }
            }
        }
        // A reopen and a new finish change the figures; nothing else on a completed day does.
        .onChange(of: day.durationSeconds) { refresh() }
        .onChange(of: day.status) { refresh() }
    }

    private func refresh() {
        summary = StrengthSessionSummary.summary(
            of: day, allMetrics: allMetrics, snapshots: snapshots,
            increment: prefs.effectiveStepKg, oneRMIncrement: prefs.oneRMIncrementKg,
            curves: loadCurves
        )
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
                RideStatTile(
                    title: String(localized: "Duration"),
                    value: summary.durationSeconds.map { IOSFormat.stopwatch($0) } ?? "—"
                )
                RideStatTile(
                    title: String(localized: "Plan"),
                    value: summary.planCompletion.map { IOSFormat.wholePercent($0) } ?? "—"
                )
                RideStatTile(title: String(localized: "Hard sets"), value: "\(summary.hardSets)")
                RideStatTile(title: String(localized: "Records"), value: "\(summary.records.count)")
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
                            .font(.caption)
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

    private func mainLiftCard(_ lift: StrengthSessionSummary.MainLift) -> some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                CapyAdaptiveStack(alignment: .firstTextBaseline) {
                    Text(lift.name)
                        .font(.capyCardTitle)
                        .foregroundStyle(CapyTheme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let topSet = lift.topSet {
                        Text(verbatim: text.topSet(topSet))
                            .font(.capyCaption)
                            .foregroundStyle(CapyTheme.muted)
                    }
                }
                CapyTileRow {
                    oneRMTile(lift)
                    RideStatTile(
                        title: String(localized: "RPE first set"),
                        value: lift.firstWorkingSetRPE.map { IOSFormat.rpe($0) } ?? "—"
                    )
                    RideStatTile(
                        title: String(localized: "RPE last set"),
                        value: lift.lastSetRPE.map { IOSFormat.rpe($0) } ?? "—"
                    )
                }
                if let deviation = lift.rpeDeviation {
                    Text("RPE vs. plan: \(IOSFormat.signedRPEPoints(deviation))")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
                if lift.estimatedOneRM == nil {
                    Label(
                        "Estimated only from sets at RPE 7 or higher with up to 8 reps.",
                        systemImage: "info.circle"
                    )
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                }
            }
        }
    }

    /// Today's estimate with its change since the last time, green when up, caution when down.
    private func oneRMTile(_ lift: StrengthSessionSummary.MainLift) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            // A tenth is precision enough for an estimate (raw values read "135.32 kg").
            ValueUnitText(formatted: lift.estimatedOneRM.map { text.weight(text.roundedToTenth($0)) } ?? "—",
                          size: .prominent)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            // Caption right under the value, as in the neighbouring RPE tiles.
            Text("e1RM")
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
            if let change = lift.oneRMChange {
                let rounded = text.roundedChange(change)
                let tint: Color = rounded == 0
                    ? CapyTheme.muted
                    : rounded > 0 ? CapyTheme.success : CapyTheme.cautionText
                Text(verbatim: text.signedWeight(change))
                    .font(.capyCaption)
                    .foregroundStyle(tint)
                if let date = lift.previousDate {
                    Text("since \(date.formatted(.dateTime.day().month(.abbreviated)))")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Buttons

    private var buttons: some View {
        VStack(spacing: CapyTheme.space12) {
            Button(action: onShowSets) {
                HStack(spacing: 2) {
                    Text("Show all sets")
                    Image(systemName: "chevron.right")
                        .accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CapyTheme.accentText)
                .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: onDone) {
                Text("Done")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CapyTheme.accentText)
                    .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, CapyTheme.space8)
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
    /// Staggered fade-in of the overview's cards, as on the ride overview.
    func overviewAppear(_ index: Int, _ shown: Bool, _ reduceMotion: Bool) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 12)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.4).delay(Double(index) * 0.06), value: shown)
    }
}
