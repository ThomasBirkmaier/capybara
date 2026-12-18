import SwiftUI
import CapybaraTraining

// MARK: - Plan the next block with Claude

/// "Plan next block with Claude" (issue #521): writes the Claude export (#507) and says what to
/// do next. With a folder the files land there, and on the Mac Claude Desktop reads them; without
/// one, or on request, the context file goes to the share sheet, e.g. into the Claude app.
/// Nothing leaves the device except through the folder the athlete chose or the share sheet.
struct BlockReviewClaudeCard: View {
    @Environment(ClaudeExchangeController.self) private var exchange

    @State private var step: Step?
    @State private var sharedFile: ExportedPDF?

    private enum Step {
        /// Written into the folder.
        case folder
        /// Handed to the share sheet.
        case shared
    }

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                StatsCardTitle("Next block")
                if exchange.isEnabled {
                    PrimaryTintButton(
                        title: "Plan next block with Claude", systemImage: "sparkles", expands: true
                    ) {
                        planNextBlock()
                    }
                    .disabled(exchange.isBusy)
                    nextStep
                    if exchange.hasFolder {
                        Button("Share context file…") { shareContext() }
                            .disabled(exchange.isBusy)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CapyTheme.accentText)
                            .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget, alignment: .leading)
                            .buttonStyle(.plain)
                    }
                    NavigationLink {
                        ClaudeExchangeScreen()
                    } label: {
                        HStack(spacing: 2) {
                            Text("Claude exchange")
                            Image(systemName: "chevron.right")
                                .accessibilityHidden(true)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CapyTheme.accentText)
                        .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("The Claude exchange is turned off in demo mode.")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
        }
        .sheet(item: $sharedFile) { file in
            ShareSheet(activityItems: [file.url])
        }
    }

    private func planNextBlock() {
        if exchange.hasFolder {
            exchange.exportOnRequest()
            step = .folder
        } else {
            shareContext()
        }
    }

    private func shareContext() {
        Task {
            guard let url = await exchange.shareFileOnRequest() else { return }
            sharedFile = ExportedPDF(url: url)
            step = .shared
        }
    }

    @ViewBuilder private var nextStep: some View {
        switch step {
        case .folder:
            folderStatus
        case .shared:
            hintKey("""
                In the Claude app, attach the file in your Capybara project and ask for the next \
                block. Claude's plan comes back as a .capyplan file: open it in Capybara.
                """)
        case nil:
            if exchange.preparing == .share {
                exportingRow
            } else if let error = exchange.lastError {
                hint(error)
            } else {
                if exchange.hasFolder {
                    hintKey("Writes your training data into the Claude exchange folder.")
                } else {
                    hintKey("Shares your training data as a file, e.g. into the Claude app.")
                }
            }
        }
    }

    @ViewBuilder private var folderStatus: some View {
        // A previous run's outcome doesn't stand in for the one just tapped.
        let status: InterchangeExportRun.Status =
            exchange.preparing == .export ? .exporting : exchange.exportRun.status
        switch status {
        case .idle, .exporting:
            exportingRow
        case .succeeded:
            Label {
                Text("""
                    Exported. On the Mac, open your Capybara project in Claude Desktop and ask \
                    Claude to plan the next block; it reads the new files from the folder.
                    """)
            } icon: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(CapyTheme.success)
            }
            .font(.capyCaption)
            .fixedSize(horizontal: false, vertical: true)
        case .failed(let message):
            hint(String(localized: "Export failed: \(message)"))
        case .timedOut:
            hint(String(localized: "The folder didn't answer within 30 seconds. iCloud may be busy — try again."))
        }
    }

    private var exportingRow: some View {
        HStack(spacing: CapyTheme.space8) {
            ProgressView()
            Text("Exporting…")
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
        }
    }

    private func hintKey(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.capyCaption)
            .foregroundStyle(CapyTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func hint(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.capyCaption)
            .foregroundStyle(CapyTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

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
                figure("\(review.completedDays)", String(localized: "Sessions"))
                figure(
                    review.adherence.planCompletion.map { IOSFormat.wholePercent($0) } ?? "—",
                    String(localized: "Plan")
                )
                figure("\(review.records.count)", String(localized: "Records"))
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
        let weeks = review.weeks == 1
            ? String(localized: "1 week") : String(localized: "\(review.weeks) weeks")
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
        var parts = [String(localized: "\(ride.rides) rides"), IOSFormat.stopwatch(ride.durationSeconds)]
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
/// one tap away. Shows nothing on any other day.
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
                    Text("See how the block went and plan the next one with Claude.")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    PrimaryTintButton(title: "Block review", systemImage: "rosette", expands: true) {
                        router.showBlockReview(block.id)
                    }
                }
            }
        }
    }
}

/// Issue #412: "Repeat block" at the end of the review — a new block from this one in the Plan
/// tab, this one left as it is.
struct BlockReviewRepeatCard: View {
    let block: TrainingBlock

    @Environment(AppRouter.self) private var router
    @State private var showForm = false
    /// The new block, opened once the form and then the review sheet have gone — a presentation
    /// change during a dismissal gets dropped (as for `AppRouter.showBlockReview(afterDialog:)`).
    @State private var repeatedID: UUID?

    var body: some View {
        CapyCard {
            Button {
                showForm = true
            } label: {
                Label("Repeat block", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CapyTheme.accentText)
                    .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
        router.blockReview = nil
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            router.openPlanningBlock(id)
        }
    }
}
