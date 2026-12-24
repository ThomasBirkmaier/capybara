import SwiftUI
import SwiftData
import CapybaraTraining

/// A ridden day (issue #473), since issue #628 on the same activity page as an imported ride
/// (`RideActivityCards`): the result in one sentence, then the page's figures, curves, bests,
/// zones and balance, with what only a ride in Capybara has woven in: its planned targets behind
/// the power line, time in target, new bests to apply (issue #469) and the intervals. Below the
/// page: the comparison with the last ride of the same session and its history (issue #627), the profile values
/// it was ridden with (issue #486) and "How hard was it?". Shown by `RideDayScreen` for a
/// ridden day, right after "Finish" and from History. The cards fade in one after another (not
/// with Reduce Motion). Issue #1043: no buttons under the page; the share image is in the ride's
/// menu ("As image", "Save to Photos"), and back is the navigation bar's back or the swipe.
struct RiddenRidePage: View {
    let day: TrainingDay
    /// Issue #1043: the share image the ride's menu asks for, and the answer of "Save to Photos".
    @Binding var image: RideImageControl
    /// Issue #1092: right after the ride was saved on this screen the cards come up one after the
    /// other, once; opened later, the page stands as it is (design language §8).
    var playsEntrance = false

    @Query private var days: [TrainingDay]
    @Query private var activities: [ExternalActivity]
    @Query private var profiles: [AthleteProfile]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL

    /// Issue #831: the RPE was given at the finish, so here it is one line ("7 · hard") until
    /// "Edit" beside it opens the scale (issue #1094); "Done" closes it again.
    @State private var editsRPE = false
    @State private var analysis: Analysis?
    @State private var note = ""
    @State private var shown = false
    /// The cards stand unless the entrance plays.
    private var isShown: Bool { shown || !playsEntrance }
    @State private var sharedImage: SharedImage?
    /// Issue #1098: Photos refused "Save to Photos"; the alert leads to the Settings app.
    @State private var needsPhotosAccess = false
    /// Issue #627: the unit and how many rides its history shows; nil with no other ride.
    @State private var history: (key: String, count: Int)?
    /// Issue #946: the RPO 1-12 test of this ride; nil when it is none.
    @State private var test: RecordPowerTest.Evaluation?
    @FocusState private var noteFocused: Bool

    /// Computed once per result: decoding the recordings is not free.
    struct Analysis {
        let summary: RideAnalysis.Summary
        let page: RideActivityPage
        let headline: RideAnalysis.Headline
        let comparison: RideAnalysis.Comparison?
        let previousDate: Date?
    }

    private struct SharedImage: Identifiable {
        let id = UUID()
        let item: Any
    }

    private var profile: PowerProfile? { day.rideScaling?.profile ?? profiles.ownProfile?.powerProfile }

    /// Only the own rides are measured against each other, by the rule of the Ride tab's lists
    /// (`RideEntry.rides`): a coached athlete's ride isn't.
    private var isOwnRide: Bool {
        day.cycle?.block?.profile?.id == profiles.ownProfile?.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
            if let analysis {
                let summary = analysis.summary
                Text(RideSummaryText.headline(analysis.headline))
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.muted)
                    .appear(0, isShown, reduceMotion)
                if let test {
                    testCard(test).appear(1, isShown, reduceMotion)
                }
                RideActivityCards(
                    rideID: day.id, riddenAt: RideHistory.riddenAt(day), page: analysis.page,
                    inTarget: summary.inTarget, cadenceInTarget: summary.cadenceInTarget,
                    hint: summary.cadenceFades ? String(localized: "Your cadence dropped towards the end.") : nil,
                    ride: summary.isRecorded ? summary : nil, profile: profile,
                    bestSuggestions: bestSuggestions(summary), onApplyBest: applyBest, compares: isOwnRide
                ) {
                    if summary.hasIntervals {
                        intervalsCard(summary)
                    }
                }
                .appear(1, isShown, reduceMotion)
                if let comparison = analysis.comparison, !comparison.isEmpty {
                    comparisonCard(comparison, since: analysis.previousDate).appear(2, isShown, reduceMotion)
                }
                if let history {
                    RideHistoryLink(key: history.key, rideCount: history.count).appear(2, isShown, reduceMotion)
                }
            }
            // Issue #486: the profile values and form the ride was ridden with.
            let settings = RideSettings.rows(day.rideScaling)
            if !settings.isEmpty || !day.rideFormChanges.isEmpty {
                settingsCard(settings).appear(3, isShown, reduceMotion)
            }
            feedbackCard.appear(4, isShown, reduceMotion)
            // Issue #521: the block's last ride leads to its review.
            BlockEndCard(day: day)
        }
        .onAppear {
            analyze()
            note = day.rideResult?.note ?? ""
            if reduceMotion || !playsEntrance {
                shown = true
            } else {
                withAnimation(CapyTheme.Motion.move) { shown = true }
            }
        }
        // RPE and note change the result too; only a new finish needs a new analysis.
        .onChange(of: day.rideResult?.finishedAt) { analyze() }
        .onChange(of: image.request) { _, request in
            guard let request else { return }
            image.request = nil
            guard let analysis, analysis.summary.isRecorded else { return }
            switch request {
            case .share: shareImage(analysis)
            case .saveToPhotos: saveToPhotos(analysis)
            }
        }
        .onChange(of: noteFocused) { _, focused in
            if !focused { saveFeedback(rpe: currentRPE) }
        }
        .onDisappear {
            saveFeedback(rpe: currentRPE)
            editsRPE = false
        }
        .sheet(item: $sharedImage) { shared in
            ShareSheet(activityItems: [shared.item])
        }
        .alert("Photos access needed", isPresented: $needsPhotosAccess) {
            Button("Open Settings") {
                if let url = OpenSystemSettingsButton.url(.app) { openURL(url) }
            }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("Capybara can't save the image without access to Photos.")
        }
    }

    private func analyze() {
        guard let summary = RideAnalysis.summarize(day, profile: profiles.ownProfile?.powerProfile) else {
            analysis = nil
            image.isAvailable = false
            return
        }
        let earlier = RideHistory.earlierRides(than: day, in: days).compactMap { ride in
            RideAnalysis.summarize(ride, profile: profiles.ownProfile?.powerProfile).map { (ride, $0) }
        }
        let previous = earlier.last { $0.1.isRecorded }
        analysis = Analysis(
            summary: summary,
            page: .trained(day, ride: summary, profile: profile),
            headline: RideAnalysis.headline(summary, previousEfficiencies: earlier.compactMap { $0.1.efficiency }),
            comparison: previous.map { RideAnalysis.compare(summary, with: $0.1) },
            previousDate: previous.map { RideHistory.riddenAt($0.0) }
        )
        image.isAvailable = summary.isRecorded
        let owner = day.cycle?.block?.profile ?? profiles.ownProfile
        test = RecordPowerTest.evaluate(day, history: owner?.powerProfileHistory, days: days)
        history = RideHistory.key(of: day).flatMap { key in
            let rides = RideHistory.rides(ofKey: key, days: days, activities: activities)
            // An imported ride without samples has no point in the history.
            let count = rides.days.count + rides.activities.filter(\.hasSeries).count
            return count > 1 ? (key, count) : nil
        }
    }

    // MARK: - Sections

    /// A card's title (issue #957).
    private func overline(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.capyCardTitle)
            .foregroundStyle(CapyTheme.ink)
    }

    private func settingsCard(_ rows: [RideSettings.Row]) -> some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                overline("Ridden with")
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), alignment: .leading),
                        count: dynamicTypeSize.isAccessibilitySize ? 2 : 3
                    ),
                    alignment: .leading, spacing: CapyTheme.space12
                ) {
                    ForEach(rows, id: \.item) { row in
                        CapyFigure(title: row.item.title, value: row.item.text(row.value))
                    }
                }
                // Issue #468: form changes taken during the ride.
                ForEach(Array(RideFormText.lines(
                    day.rideFormChanges, planned: day.rideSegmentsBeforeBrake
                ).enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line)
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
        }
    }

    private func comparisonCard(_ comparison: RideAnalysis.Comparison, since date: Date?) -> some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                if let date {
                    Text("Compared with \(date.formatted(.dateTime.day().month(.abbreviated)))")
                        .capySubhead()
                        .foregroundStyle(CapyTheme.muted)
                }
                CapyTileRow {
                    deltaTile(String(localized: "Efficiency"), comparison.efficiency, .efficiency, step: 0.01) {
                        IOSFormat.signedChange($0, fractionDigits: 2)
                    }
                    deltaTile(String(localized: "Heart rate"), comparison.heartRate, .heartRate, step: 1) {
                        "\(IOSFormat.signedChange($0)) bpm"
                    }
                    deltaTile(String(localized: "Decoupling"), comparison.decoupling, .decoupling, step: 0.1) {
                        "\(IOSFormat.signedChange($0, fractionDigits: 1)) %"
                    }
                }
            }
        }
    }

    /// The change, green when better, caution when worse. Issue #1094: only a change beyond the
    /// ride-to-ride noise takes a colour (`RideComparisonTone`), a smaller one stays grey, and a
    /// change that rounds to nothing at the shown `step` reads "±0".
    private func deltaTile(
        _ title: String, _ delta: RideAnalysis.Delta?, _ figure: RideComparisonTone.Figure, step: Double,
        format: (Double) -> String
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let delta {
                let change = (delta.change / step).rounded() * step
                Text(verbatim: change == 0 ? "±0" : format(change))
                    .font(.capyNum)
                    .foregroundStyle(change == 0 ? CapyTheme.muted : Self.tint(of: delta, figure))
            } else {
                Text(verbatim: "—").font(.capyNum).foregroundStyle(CapyTheme.muted)
            }
            Text(title)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private static func tint(of delta: RideAnalysis.Delta, _ figure: RideComparisonTone.Figure) -> Color {
        switch RideComparisonTone.tone(of: delta, figure) {
        case .better: CapyTheme.success
        case .worse: CapyTheme.cautionText
        case .steady: CapyTheme.muted
        }
    }

    // MARK: - How hard was it?

    private var currentRPE: Int? { day.rideResult?.rpe.map { Int($0.rounded()) } }

    /// Issue #1094: the RPE as one line with "Edit"; the scale shows only while editing.
    private var feedbackCard: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                HStack(spacing: CapyTheme.space8) {
                    overline("How hard was it?")
                    Spacer(minLength: 0)
                    if let rpe = currentRPE {
                        Text(verbatim: RideSummaryText.rpe(rpe))
                            .font(.capyLabel)
                            .foregroundStyle(editsRPE ? CapyTheme.accentText : CapyTheme.ink)
                            .accessibilityIdentifier("rideRPEValue")
                    }
                    Button {
                        withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) { editsRPE.toggle() }
                    } label: {
                        Text(editsRPE ? LocalizedStringKey("Done") : "Edit")
                            .font(.capyLabel.weight(.semibold))
                            .foregroundStyle(CapyTheme.accentText)
                            .padding(.leading, CapyTheme.space8)
                            .frame(minHeight: CapyTheme.minTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.capyPress)
                    .accessibilityLabel(Text(editsRPE ? LocalizedStringKey("Done") : "Edit RPE"))
                    .accessibilityIdentifier(editsRPE ? "rideRPEDone" : "rideRPEEdit")
                }
                if editsRPE {
                    RideRPEScale(value: currentRPE) { saveFeedback(rpe: $0) }
                        .transition(.opacity)
                }
                TextField("Note", text: $note, axis: .vertical)
                    .font(.capyRowTitle)
                    .lineLimit(1...4)
                    .focused($noteFocused)
            }
        }
    }

    private func saveFeedback(rpe: Int?) {
        RideDayActions.setFeedback(rpe: rpe, note: note, on: day, context: modelContext)
    }
}

// MARK: - Bests (issue #469)

extension RiddenRidePage {
    private func bestSuggestions(_ summary: RideAnalysis.Summary) -> [RideBests.Suggestion] {
        RideBests.suggestions(
            summary.bests, profile: profiles.ownProfile?.powerProfile, riddenAt: RideHistory.riddenAt(day),
            isThresholdTest: test != nil
        )
    }

    /// Writes the value into the own profile and its history from the ride's start (issue #631);
    /// the card's row disappears with it.
    private func applyBest(_ suggestion: RideBests.Suggestion) {
        guard let athlete = profiles.ownProfile, let current = athlete.powerProfile else { return }
        let riddenAt = RideHistory.riddenAt(day)
        athlete.applyPowerProfileValue(
            suggestion.value.profileValue, of: RideBests.apply(suggestion, to: current, riddenAt: riddenAt),
            from: riddenAt
        )
        modelContext.saveChanges()
    }
}

// MARK: - RPO 1-12 test (issue #946)

extension RiddenRidePage {
    private func testCard(_ test: RecordPowerTest.Evaluation) -> some View {
        let riddenAt = RideHistory.riddenAt(day)
        let current = profiles.ownProfile?.powerProfile
        let isOwn = RideHistory.isOwnTraining(day)
        return RideTestCard(
            evaluation: test,
            isApplied: isOwn && RecordPowerTest.isApplied(test, profile: current, riddenAt: riddenAt),
            canApply: RecordPowerTest.canApply(test, isOwnTraining: isOwn, profile: current, riddenAt: riddenAt),
            onApply: { applyTest(test) }
        )
    }

    /// Writes the test's FTP into the own profile and its history from the ride's start, also a
    /// lower one; the card then shows it as applied.
    private func applyTest(_ test: RecordPowerTest.Evaluation) {
        guard RideHistory.isOwnTraining(day), let athlete = profiles.ownProfile,
              let current = athlete.powerProfile
        else { return }
        let riddenAt = RideHistory.riddenAt(day)
        athlete.applyPowerProfileValue(
            .threshold, of: RecordPowerTest.apply(test, to: current, riddenAt: riddenAt), from: riddenAt
        )
        modelContext.saveChanges()
    }
}

// MARK: - Intervals

extension RiddenRidePage {
    private func intervalsCard(_ summary: RideAnalysis.Summary) -> some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                overline("Per interval")
                if dynamicTypeSize.isAccessibilitySize {
                    intervalsList(summary)
                } else {
                    intervalsGrid(summary)
                }
            }
        }
    }

    /// The table's columns no longer fit side by side at the accessibility type sizes (issue
    /// #698): each interval is its name, its averages in one line and its share in target.
    private func intervalsList(_ summary: RideAnalysis.Summary) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.space12) {
            ForEach(summary.intervals, id: \.index) { interval in
                VStack(alignment: .leading, spacing: CapyTheme.space4) {
                    Text(interval.name)
                        .font(.capyLabel)
                        .foregroundStyle(CapyTheme.ink)
                    Text(verbatim: averagesLine(interval))
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                    inTargetBar(interval.inTarget)
                    if summary.balanceLeft != nil {
                        balanceCell(interval.balanceLeft)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func averagesLine(_ interval: RideAnalysis.Interval) -> String {
        let values: [(Double?, TargetCorridor.Metric)] = [
            (interval.avgPower, .power), (interval.avgHeartRate, .heartRate), (interval.avgCadence, .cadence)
        ]
        return values
            .compactMap { value, metric in value.map { "\(Int($0.rounded())) \(metric.unit)" } }
            .joined(separator: " · ")
    }

    /// With the pedals' "L / R" column the names no longer fit beside the figures (issue #501,
    /// "Threshol…" at 402 pt): each name then stands on its own line above its figures.
    private func intervalsGrid(_ summary: RideAnalysis.Summary) -> some View {
        let hasBalance = summary.balanceLeft != nil
        return Grid(alignment: .leading, horizontalSpacing: CapyTheme.space8, verticalSpacing: CapyTheme.space8) {
            GridRow {
                if !hasBalance {
                    Text("Interval")
                }
                Text(verbatim: TargetCorridor.Metric.power.unit)
                Text(verbatim: TargetCorridor.Metric.heartRate.unit)
                Text(verbatim: TargetCorridor.Metric.cadence.unit)
                Text("In target")
                if hasBalance {
                    Text(verbatim: "L / R")
                }
            }
            .capySubhead()
            .foregroundStyle(CapyTheme.muted)
            ForEach(summary.intervals, id: \.index) { interval in
                if hasBalance {
                    Text(interval.name)
                        .font(.capyLabel)
                        .foregroundStyle(CapyTheme.ink)
                        .lineLimit(2)
                        .padding(.top, CapyTheme.space4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    GridRow(alignment: .center) {
                        number(interval.avgPower)
                        number(interval.avgHeartRate)
                        number(interval.avgCadence)
                        inTargetBar(interval.inTarget)
                        balanceCell(interval.balanceLeft)
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    GridRow(alignment: .center) {
                        Text(interval.name)
                            .font(.capyLabel)
                            .foregroundStyle(CapyTheme.ink)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        number(interval.avgPower)
                        number(interval.avgHeartRate)
                        number(interval.avgCadence)
                        inTargetBar(interval.inTarget)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func number(_ value: Double?) -> some View {
        Text(verbatim: value.map { "\(Int($0.rounded()))" } ?? "—")
            .font(.capyNum)
            .foregroundStyle(value == nil ? CapyTheme.muted : CapyTheme.ink)
            .fixedSize()
    }

    /// Issue #495: the interval's split, a green dot when balanced, yellow otherwise.
    private func balanceCell(_ left: Double?) -> some View {
        HStack(spacing: CapyTheme.space4) {
            if let left {
                Circle()
                    .fill(RideBalance.isBalanced(left) ? CapyTheme.success : CapyTheme.caution)
                    .frame(width: 6, height: 6)
            }
            Text(verbatim: left.map { RideBalanceText.split($0) } ?? "—")
                .font(.capyCaption)
                .foregroundStyle(left == nil ? CapyTheme.muted : CapyTheme.ink)
        }
        .fixedSize()
    }

    /// Green from 92 %, yellow below.
    private func inTargetBar(_ share: Double?) -> some View {
        HStack(spacing: CapyTheme.space4) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(RideZoneStyle.barTrack)
                .frame(width: 40, height: 6)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill((share ?? 0) >= RideAnalysis.inTargetShare ? CapyTheme.success : CapyTheme.caution)
                        .frame(width: 40 * CGFloat(min(1, max(0, share ?? 0))), height: 6)
                }
            Text(verbatim: share.map { RideSummaryText.percent($0) } ?? "—")
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .fixedSize()
        }
    }
}

// MARK: - Share image (issue #482)

extension RiddenRidePage {
    /// Renders the 4:5 share card and hands it to the share sheet as `<ride name>.png` (issue
    /// #482). Nothing leaves the device until the rider picks a target there.
    private func shareImage(_ analysis: Analysis) {
        guard let card = renderCard(analysis) else { return }
        if let item = RideImageItem.make(image: card, name: day.rideName) {
            sharedImage = SharedImage(item: item)
        } else {
            sharedImage = SharedImage(item: card)
        }
    }

    /// Saves the share card straight into Photos (issue #482).
    private func saveToPhotos(_ analysis: Analysis) {
        guard let card = renderCard(analysis) else { return }
        Task {
            switch await RidePhotoSaver.save(card) {
            case .saved: image.status = String(localized: "Saved to Photos.")
            case .denied: needsPhotosAccess = true
            case .failed: image.status = String(localized: "The image could not be saved.")
            }
        }
    }

    private func renderCard(_ analysis: Analysis) -> UIImage? {
        let card = RideShareCard(
            date: RideHistory.riddenAt(day), name: day.rideName,
            headline: RideSummaryText.headline(analysis.headline),
            summary: analysis.summary, comparison: analysis.comparison, profile: profile
        )
        let renderer = ImageRenderer(content: card)
        renderer.scale = RideShareCard.scale
        return renderer.uiImage
    }
}

/// Issue #1043: what the ride's menu and the page share about the share image. The menu offers
/// it only for a recorded ride (`isAvailable`), asks for it with `request`, and shows `status`,
/// the answer of "Save to Photos", for a moment.
struct RideImageControl: Equatable {
    enum Request: Equatable {
        case share
        case saveToPhotos
    }

    var isAvailable = false
    var request: Request?
    var status: String?
}

private extension View {
    /// Issue #1092: the cards rise one after the other with the one spring, only on the entrance.
    func appear(_ index: Int, _ shown: Bool, _ reduceMotion: Bool) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 12)
            .animation(reduceMotion ? nil : CapyTheme.Motion.move.delay(Double(index) * 0.06), value: shown)
    }
}
