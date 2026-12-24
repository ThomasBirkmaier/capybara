import SwiftUI
import CapybaraTraining

// MARK: - Share image

/// The review as a 4:5 image (issue #521), drawn like the ride's share card (`RideShareCard`):
/// block name and period, the main lifts' estimated 1RM start → end, plan completion and records.
/// No name of the athlete, no location.
struct BlockReviewShareCard: View {
    let review: BlockReview.Review
    let text: BlockReviewText

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: text.period(review))
                    .capySubhead()
                    .foregroundStyle(CapyTheme.muted)
                Text(verbatim: review.name.isEmpty ? String(localized: "Block") : review.name)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(CapyTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            HStack(alignment: .top, spacing: 12) {
                figure("\(review.completedDays)", CountCaption.sessions(review.completedDays))
                figure(
                    review.adherence.planCompletion.map { IOSFormat.wholePercent($0) } ?? "—",
                    String(localized: "Plan")
                )
                figure("\(review.records.count)", CountCaption.records(review.records.count))
            }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(review.lifts.prefix(5)) { lift in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: lift.name)
                                .font(.system(size: 15))
                                .foregroundStyle(CapyTheme.ink)
                            Text(verbatim: text.startToEnd(lift))
                                .font(.system(size: 12).monospacedDigit())
                                .foregroundStyle(CapyTheme.muted)
                        }
                        Spacer()
                        if let change = lift.change {
                            Text(verbatim: text.change(lift))
                                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                                .foregroundStyle(text.tint(change) ?? CapyTheme.muted)
                        }
                    }
                }
            }
            if let ride = review.ride {
                Text(verbatim: text.rideLine(ride))
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(CapyTheme.muted)
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Text(verbatim: "Capybara")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(CapyTheme.accentText)
            }
        }
        .padding(24)
        .frame(width: RideShareCard.size.width, height: RideShareCard.size.height, alignment: .topLeading)
        .background(CapyTheme.background)
        .environment(\.colorScheme, .dark)
    }

    private func figure(_ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value)
                .font(.system(size: 24, weight: .semibold).monospacedDigit())
                .foregroundStyle(CapyTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(verbatim: caption)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(CapyTheme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Text

/// The review's wording, kept apart from the views like `StrengthSummaryText`.
struct BlockReviewText {
    let unit: UnitSystem

    private var strength: StrengthSummaryText { StrengthSummaryText(unit: unit) }

    /// "12 Oct – 23 Nov · 6 weeks"
    func period(_ review: BlockReview.Review) -> String {
        let weeks = CountText.weeks(review.weeks)
        guard let first = review.firstDate, let last = review.lastDate else { return weeks }
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        return "\(first.formatted(style)) – \(last.formatted(style)) · \(weeks)"
    }

    /// "122.5 → 130 kg ± 3 kg", or the one value when start and end are the same day. The band
    /// is the end's (issue #745: both are the running estimate).
    func startToEnd(_ lift: BlockReview.LiftChange) -> String {
        guard let start = lift.start, let end = lift.end else {
            return String(localized: "No rated set for an estimate")
        }
        let endText = strength.weight(strength.roundedToTenth(end.value)) + band(lift.endBand)
        guard lift.change != nil else { return String(localized: "e1RM \(endText)") }
        let startText = IOSFormat.weight(strength.roundedToTenth(start.value), unit: unit)
        return "\(startText) → \(endText)"
    }

    /// " ± 3 kg" to half a display unit, empty without a band.
    private func band(_ kilograms: Double?) -> String {
        guard let kilograms, kilograms > 0 else { return "" }
        let spread = (unit.fromKg(kilograms) * 2).rounded() / 2
        return " ± \(IOSFormat.weight(spread)) \(unit.unitLabel)"
    }

    /// "+7.5 kg · +6 %"
    func change(_ lift: BlockReview.LiftChange) -> String {
        guard let change = lift.change else { return "" }
        let weight = strength.signedWeight(change)
        guard let relative = lift.relativeChange else { return weight }
        return "\(weight) · \(IOSFormat.signedPercent(relative))"
    }

    /// A gain in `success`, a loss in `cautionText`, no change the neutral tag (nil) (#957).
    func tint(_ change: Double) -> Color? {
        let rounded = strength.roundedChange(change)
        if rounded > 0 { return CapyTheme.success }
        if rounded < 0 { return CapyTheme.cautionText }
        return nil
    }

    /// "1.42 → 1.51 W/beat"
    func efficiency(_ change: RideTrend.Change) -> String {
        let first = RideHistoryText.value(change.first, .efficiency)
        let last = RideHistoryText.value(change.last, .efficiency)
        return "\(first) → \(last) " + String(localized: "W/beat")
    }

    /// "8 rides · 6:12:40 · 3,450 kJ"
    func rideLine(_ ride: BlockReview.RideFigures) -> String {
        var parts = [CountText.rides(ride.rides), IOSFormat.stopwatch(ride.durationSeconds)]
        if ride.kilojoules != nil { parts.append(RideSummaryText.kilojoules(ride.kilojoules)) }
        return parts.joined(separator: " · ")
    }

    /// "Before: 105 kg × 5 @ RPE 8, e1RM 122.5 kg · After: 105 kg × 5 @ RPE 7, RPE −1 at the same set"
    func deloadLine(_ lift: BlockReview.DeloadLift) -> String {
        let before = String(localized: "Before: \(reading(lift.before))")
        guard let after = lift.after else { return before }
        var line = before + " · " + String(localized: "After: \(reading(after))")
        if let rpe = lift.rpeChange {
            line += " · " + String(localized: "RPE \(IOSFormat.signedRPEPoints(rpe)) at the same set")
        } else if let change = lift.oneRMChange {
            line += " · " + String(localized: "e1RM \(strength.signedWeight(change))")
        }
        return line
    }

    /// "105 kg × 5 @ RPE 8, e1RM 122.5 kg"
    private func reading(_ reading: BlockReview.Reading) -> String {
        var parts: [String] = []
        if let weight = reading.topWeight, let reps = reading.topReps {
            var set = "\(strength.weight(weight)) × \(reps)"
            if let rpe = reading.firstWorkingSetRPE { set += " @ RPE \(IOSFormat.rpe(rpe))" }
            parts.append(set)
        }
        if let value = reading.estimatedOneRM {
            parts.append(String(localized: "e1RM \(strength.weight(strength.roundedToTenth(value)))"))
        }
        return parts.isEmpty ? "—" : parts.joined(separator: ", ")
    }
}

// MARK: - End of a block

/// On the overview of a block's last session (issue #521): the block is done, and its review is
/// one tap away, as a page in the Plan tab (issue #1019). Shows nothing on any other day.
struct BlockEndCard: View {
    let day: TrainingDay

    @Environment(AppRouter.self) private var router

    var body: some View {
        if BlockReview.endsBlock(day), let block = day.cycle?.block {
            CapyCard {
                VStack(alignment: .leading, spacing: CapyTheme.space12) {
                    StatsCardTitle("Block complete")
                    Text(verbatim: block.name.isEmpty ? String(localized: "Block") : block.name)
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.ink)
                    PrimaryTintButton(title: "Block review", systemImage: "rosette", expands: true) {
                        router.openBlockReview(of: block)
                    }
                    .accessibilityHint(reviewHint)
                }
            }
        }
    }

    /// Issue #1020: from a session on another tab the review switches to Plan. The button has a
    /// symbol of its own, so only its hint names the tab; on Plan's own session it stays there.
    private var reviewHint: Text {
        router.selectedTab == .planning ? Text(verbatim: "") : Text("Shows the review in Plan")
    }
}

/// Issue #412: "Repeat block" at the end of the review after "Close block" or "Block complete" — a
/// new block from this one in the Plan tab, this one left as it is. The card's only action (#973):
/// planning with Claude needs no button here, since the exchange folder already holds the current
/// data, and exporting or sharing by hand lives in Settings › Claude exchange.
struct BlockReviewRepeatCard: View {
    let block: TrainingBlock

    @Environment(AppRouter.self) private var router
    @State private var showForm = false
    /// The new block, opened once the form has gone (a push during the dismissal can land at the
    /// wrong depth), as in `EarlierBlockScreen`.
    @State private var repeatedID: UUID?

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                StatsCardTitle("Next block")
                Button {
                    showForm = true
                } label: {
                    Label("Repeat block", systemImage: "arrow.clockwise")
                        .font(.capyLabel.weight(.semibold))
                        .foregroundStyle(CapyTheme.accentText)
                        .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.capyPress)
            }
        }
        .sheet(isPresented: $showForm, onDismiss: openRepeated) {
            BlockFormSheet(block: nil, repeating: block) { created in
                repeatedID = created.id
            }
        }
    }

    private func openRepeated() {
        guard let id = repeatedID else { return }
        repeatedID = nil
        // Review CR19: a coached athlete's repeated block opens under that athlete, as every other way.
        let athlete = block.profile?.isCoachedAthlete == true ? block.profile?.id : nil
        router.openPlanningBlock(id, coachedAthleteID: athlete)
    }
}
