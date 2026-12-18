import SwiftUI
import SwiftData
import CapybaraTraining

/// Every ride of one unit (issue #474, mockup "8 · History of one session"): page 1 shows five
/// charts on one screen — efficiency, power, heart rate, cadence and decoupling — on a shared
/// date axis with the last power test marked; page 2 (swipe) the figures and all rides, two of
/// which can be compared. Opened from a library ride ("All rides of this unit") and from a
/// ride's overview ("History ›"). Issue #627: imported rides of the same workout join it, and
/// an imported ride on the trainer opens the history of its own workout. Issue #856: only the
/// opened version of a template is charted and compared; the lineage's other versions are listed
/// under the rides, each opening its own history.
struct RideHistoryScreen: View {
    /// `RideHistory.key` of the unit, or `RideHistory.key(of:)` of an imported ride.
    let key: String

    @Query private var days: [TrainingDay]
    @Query private var activities: [ExternalActivity]
    @Query private var profiles: [AthleteProfile]
    @State private var points: [RideTrend.Point] = []
    @State private var title = String(localized: "Ride")
    @State private var selection: [UUID] = []
    @State private var page = 0
    @State private var comparing: ComparePair?
    /// What `points` was worked out from (performance review M4): coming back from a ride or the
    /// comparison doesn't measure every ride of the unit again.
    @State private var loadedFor: LoadKey?

    private struct LoadKey: Equatable {
        var rideIDs: [UUID]
        var profile: PowerProfile?
    }

    struct ComparePair: Identifiable {
        let newer: UUID
        let older: UUID
        var id: String { "\(newer)-\(older)" }
    }

    private var rides: (days: [TrainingDay], activities: [ExternalActivity]) {
        RideHistory.rides(ofKey: key, days: days, activities: activities)
    }

    /// The newest ride's name.
    private func newestName(_ rides: (days: [TrainingDay], activities: [ExternalActivity])) -> String {
        let newestDay = rides.days.last
        let newestActivity = rides.activities.last
        let name: String
        if let newestDay, let newestActivity {
            let dayIsNewer = RideHistory.riddenAt(newestDay) >= newestActivity.startDate
            name = dayIsNewer ? newestDay.rideName : newestActivity.name
        } else {
            name = newestDay?.rideName ?? newestActivity?.name ?? ""
        }
        return name.isEmpty ? String(localized: "Ride") : name
    }

    var body: some View {
        TabView(selection: $page) {
            trendPage.tag(0)
            figuresPage.tag(1)
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        .indexViewStyle(.page(backgroundDisplayMode: .interactive))
        .background(CapyTheme.background)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: loadIfNeeded)
        .onChange(of: rideIDs) { loadIfNeeded() }
        .sheet(item: $comparing) { pair in
            RideCompareSheet(newerID: pair.newer, olderID: pair.older)
        }
    }

    private var rideIDs: [UUID] {
        let rides = rides
        return rides.days.map(\.id) + rides.activities.map(\.id)
    }

    private func loadIfNeeded() {
        let key = LoadKey(rideIDs: rideIDs, profile: profiles.ownProfile?.powerProfile)
        guard key != loadedFor else { return }
        loadedFor = key
        load()
    }

    private func load() {
        let rides = rides
        let profile = profiles.ownProfile?.powerProfile
        title = newestName(rides)
        // Issue #627: beside imported rides, which have no plan, Capybara rides are measured over
        // the whole ride too, so every point means the same.
        let wholeRide = rides.activities.contains(where: \.hasSeries)
        points = (RideTrend.points(rides.days, profile: profile, wholeRide: wholeRide)
            + RideTrend.points(rides.activities, profile: profile))
            .sorted { $0.date < $1.date }
        let ids = Set(points.map(\.dayID))
        selection = selection.filter(ids.contains)
        if selection.isEmpty, points.count >= 2, let first = points.first, let last = points.last {
            selection = [first.dayID, last.dayID]
        }
    }

    // MARK: - Page 1

    private var trendPage: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space12) {
            VStack(alignment: .leading, spacing: CapyTheme.space4) {
                if let first = points.first {
                    Text("\(points.count) rides · since \(first.date.formatted(.dateTime.day().month(.abbreviated)))")
                        .capySubhead()
                        .foregroundStyle(CapyTheme.muted)
                }
                Text(title)
                    .font(.capyScreenTitle)
                    .foregroundStyle(CapyTheme.ink)
                Text(RideHistoryText.headline(RideTrend.headline(points)))
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(RideTrend.Metric.charts, id: \.self) { metric in
                RideTrendRow(metric: metric, points: points, testedAt: testDate)
                    .frame(maxHeight: .infinity)
            }
            dateAxis
            Button {
                withAnimation { page = 1 }
            } label: {
                HStack(spacing: 2) {
                    Text("Swipe for figures and all rides")
                    Image(systemName: "chevron.right")
                        .accessibilityHidden(true)
                }
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, CapyTheme.space32)
        }
        .padding(.horizontal, CapyTheme.screenMargin)
        .padding(.top, CapyTheme.space8)
    }

    /// The last power test (#462), when it falls inside the history.
    private var testDate: Date? {
        guard let tested = profiles.ownProfile?.powerProfile?.testedAt,
              let first = points.first?.date, let last = points.last?.date,
              tested >= first, tested <= last else { return nil }
        return tested
    }

    private var dateAxis: some View {
        HStack {
            if let first = points.first?.date {
                Text(first.formatted(.dateTime.day().month(.abbreviated)))
            }
            Spacer()
            if points.count > 1, let last = points.last?.date {
                Text(last.formatted(.dateTime.day().month(.abbreviated)))
            }
        }
        .font(.capyMicro)
        .foregroundStyle(CapyTheme.muted)
    }

    // MARK: - Page 2

    private var figuresPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: CapyTheme.space8) {
                    ForEach(RideTrend.Metric.tiles, id: \.self) { metric in
                        tile(metric)
                    }
                }
                CapyCard {
                    VStack(alignment: .leading, spacing: CapyTheme.space12) {
                        Text("All rides")
                            .font(.capyCardTitle)
                            .foregroundStyle(CapyTheme.ink)
                        ridesTable
                    }
                }
                compareButton
                RideOtherVersionsCard(key: key)
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.top, CapyTheme.space8)
            .padding(.bottom, CapyTheme.space32 * 2)
        }
    }

    private func tile(_ metric: RideTrend.Metric) -> some View {
        let change = RideTrend.change(points, metric)
        let last = points.last.flatMap { metric.value($0) }
        return CapyCard(padding: CapyTheme.space12) {
            VStack(alignment: .leading, spacing: 2) {
                ValueUnitText(formatted: last.map { RideHistoryText.value($0, metric) } ?? "—",
                              size: .prominent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(RideHistoryText.title(metric))
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                    .lineLimit(1)
                if let change {
                    Text(verbatim: RideHistoryText.delta(change.delta, metric))
                        .font(.capyCaption.weight(.semibold))
                        .foregroundStyle(RideHistoryText.isZero(change.delta, metric)
                            ? CapyTheme.muted : RideHistoryText.tint(change.verdict))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var ridesTable: some View {
        Grid(alignment: .leading, horizontalSpacing: CapyTheme.space8, verticalSpacing: CapyTheme.space8) {
            GridRow {
                Color.clear.frame(width: 22, height: 1)
                Text("Date")
                Text(verbatim: "W")
                Text(verbatim: "bpm")
                Text(verbatim: "rpm")
                Text("W/beat")
            }
            .capySubhead()
            .foregroundStyle(CapyTheme.muted)
            ForEach(points.reversed(), id: \.dayID) { point in
                let isSelected = selection.contains(point.dayID)
                GridRow(alignment: .center) {
                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                        .foregroundStyle(isSelected ? CapyTheme.accentText : CapyTheme.muted)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(point.date.formatted(.dateTime.day().month(.abbreviated)))
                            .font(.capyLabel)
                            .foregroundStyle(CapyTheme.ink)
                        if point.formPercent != 0 {
                            Text(String(localized: "Form \(PercentFormat.signed(point.formPercent))"))
                                .font(.capyMicro)
                                .foregroundStyle(CapyTheme.muted)
                        } else if let note = RideHistory.noteLine(point.note) {
                            Text(verbatim: note)
                                .font(.capyMicro)
                                .foregroundStyle(CapyTheme.muted)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    cell(point.summary.workPower, "%.0f")
                    cell(point.summary.workHeartRate, "%.0f")
                    cell(point.summary.workCadence, "%.0f")
                    cell(point.summary.efficiency, "%.2f")
                }
                .contentShape(Rectangle())
                .onTapGesture { selection = RideTrend.toggle(point.dayID, in: selection) }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
    }

    private func cell(_ value: Double?, _ format: String) -> some View {
        Text(verbatim: value.map { String(format: format, locale: .current, $0) } ?? "—")
            .font(.capyNum)
            .foregroundStyle(value == nil ? CapyTheme.muted : CapyTheme.ink)
            .fixedSize()
    }

    /// "Compare 17 Nov with 6 Oct", active with two rides ticked.
    private var compareButton: some View {
        let picked = points.filter { selection.contains($0.dayID) }.sorted { $0.date > $1.date }
        let dates = picked.map { $0.date.formatted(.dateTime.day().month(.abbreviated)) }
        let title: LocalizedStringKey = dates.count == 2
            ? "Compare \(dates[0]) with \(dates[1])"
            : "Tick two rides to compare"
        return PrimaryTintButton(title: title, systemImage: "square.split.2x1", expands: true) {
            guard picked.count == 2 else { return }
            comparing = ComparePair(newer: picked[0].dayID, older: picked[1].dayID)
        }
        .disabled(picked.count != 2)
    }
}

/// `RideHistoryScreen` as a sheet with its own stack, for screens outside the Ride tab.
struct RideHistorySheet: View {
    let key: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            RideHistoryScreen(key: key)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                // Issue #856: another version of the unit opens within the sheet.
                .navigationDestination(for: RideRoute.self) { route in
                    if case .history(let other) = route {
                        RideHistoryScreen(key: other)
                    }
                }
        }
    }
}

// MARK: - One chart

/// One figure over the rides: a coloured dot, title and a short explanation, the change since
/// the first ride (efficiency: since the first two, issue #748; green better, caution worse, none
/// for cadence), and the line with a point per
/// ride; values only at the first and last point. The line draws in once.
struct RideTrendRow: View {
    let metric: RideTrend.Metric
    let points: [RideTrend.Point]
    let testedAt: Date?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0

    /// Whether any ride was measured in its intervals; imported rides are over the whole ride.
    private var inIntervals: Bool {
        points.contains { !$0.summary.intervals.isEmpty }
    }

    private var values: [(Date, Double)] {
        points.compactMap { point in metric.value(point).map { (point.date, $0) } }
    }

    /// The change shown next to the title; for efficiency judged like the sentence above the
    /// charts, beyond the ride-to-ride noise (issue #748).
    private var change: RideTrend.Change? {
        metric == .efficiency ? RideTrend.efficiencyChange(points) : RideTrend.change(points, metric)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: CapyTheme.space8) {
                Circle().fill(RideHistoryText.color(metric)).frame(width: 8, height: 8)
                Text(RideHistoryText.title(metric))
                    .font(.capyLabel)
                    .foregroundStyle(CapyTheme.ink)
                Text(RideHistoryText.explanation(metric, inIntervals: inIntervals))
                    .font(.capyMicro)
                    .foregroundStyle(CapyTheme.muted)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let change {
                    Text(verbatim: RideHistoryText.delta(change.delta, metric))
                        .font(.capyCaption.weight(.semibold))
                        .foregroundStyle(RideHistoryText.isZero(change.delta, metric)
                            ? CapyTheme.muted : RideHistoryText.tint(change.verdict))
                }
            }
            Canvas { context, size in draw(context, size) }
                .frame(minHeight: 36)
                .mask(alignment: .leading) {
                    GeometryReader { proxy in
                        Rectangle().frame(width: proxy.size.width * (reduceMotion ? 1 : progress))
                    }
                }
                .canvasReadout(sized: { fraction, size in readout(at: fraction, size: size) })
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(RideHistoryText.title(metric)))
        .accessibilityValue(Text(accessibilityValue))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.2)) { progress = 1 }
        }
    }

    private var accessibilityValue: String {
        guard let first = values.first, let last = values.last else { return "—" }
        return "\(RideHistoryText.value(first.1, metric)) → \(RideHistoryText.value(last.1, metric))"
    }

    /// Where the dates and values sit in a canvas of `size`, shared by the drawing and the readout.
    private struct Layout {
        let x: (Date) -> CGFloat
        let y: (Double) -> CGFloat
        /// The values at the precision they're shown at.
        let shown: [(date: Date, value: Double)]
    }

    private func layout(_ size: CGSize) -> Layout? {
        guard let start = points.first?.date, let end = points.last?.date else { return nil }
        let span = max(end.timeIntervalSince(start), 1)
        let inset: CGFloat = 26
        let width = max(1, size.width - 2 * inset)
        let count = points.count
        let x: (Date) -> CGFloat = { date in
            count < 2 ? size.width / 2 : inset + CGFloat(date.timeIntervalSince(start) / span) * width
        }
        // Issue #484: values are drawn at the precision they're shown at, so two rides labelled
        // "130" lie flat, and the axis spans at least ten such steps, so a 1 bpm change doesn't
        // fill the whole height.
        let step = RideHistoryText.step(metric)
        let shown = values.map { (date: $0.0, value: ($0.1 / step).rounded() * step) }
        let numbers = shown.map(\.value)
        guard let lowest = numbers.min(), let highest = numbers.max() else { return nil }
        let middle = (lowest + highest) / 2
        let low = min(lowest, middle - step * 5)
        let high = max(highest, middle + step * 5)
        let labelRoom: CGFloat = 12
        let y: (Double) -> CGFloat = { value in
            labelRoom + (1 - CGFloat((value - low) / (high - low))) * (size.height - 2 * labelRoom)
        }
        return Layout(x: x, y: y, shown: shown)
    }

    /// The ride nearest the finger (issue #865): its date and the value as shown.
    private func readout(at fraction: Double, size: CGSize) -> ChartReadoutContent<Double>? {
        guard size.width > 0, size.height > 0, let layout = layout(size) else { return nil }
        let positions = layout.shown.map { Double(layout.x($0.date)) }
        guard let index = ChartReadout.nearestIndex(to: fraction * size.width, in: positions) else {
            return nil
        }
        let entry = layout.shown[index]
        return ChartReadoutContent(
            x: positions[index] / size.width, title: ReadoutText.day(entry.date),
            rows: [ChartReadoutRow(
                RideHistoryText.title(metric), RideHistoryText.value(entry.value, metric),
                color: RideHistoryText.color(metric), y: Double(layout.y(entry.value) / size.height)
            )]
        )
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        guard let layout = layout(size) else { return }
        let x = layout.x
        let y = layout.y
        let shown = layout.shown
        if let testedAt {
            var marker = Path()
            marker.move(to: CGPoint(x: x(testedAt), y: 0))
            marker.addLine(to: CGPoint(x: x(testedAt), y: size.height))
            context.stroke(
                marker, with: .color(CapyTheme.muted),
                style: StrokeStyle(lineWidth: 1, dash: [3, 3])
            )
        }
        let color = RideHistoryText.color(metric)
        var line = Path()
        for (index, entry) in shown.enumerated() {
            let point = CGPoint(x: x(entry.date), y: y(entry.value))
            if index == 0 { line.move(to: point) } else { line.addLine(to: point) }
        }
        context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        for (index, entry) in shown.enumerated() {
            let point = CGPoint(x: x(entry.date), y: y(entry.value))
            let dot = CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)
            context.fill(Path(ellipseIn: dot), with: .color(color))
            guard index == 0 || index == shown.count - 1 else { continue }
            let label = Text(verbatim: RideHistoryText.value(entry.value, metric))
                .font(.capyMicro)
                .foregroundStyle(CapyTheme.muted)
            let above = point.y > size.height / 2
            context.draw(label, at: CGPoint(x: point.x, y: point.y + (above ? -9 : 9)))
        }
    }
}

// MARK: - Wording

enum RideHistoryText {
    static func headline(_ headline: RideTrend.Headline) -> String {
        switch headline {
        case let .fitter(power, heartRate, halved):
            var parts = [String(localized: "Fitter: \(signed(power)) W at \(beats(heartRate))")]
            if halved { parts.append(String(localized: "decoupling halved")) }
            return parts.joined(separator: ", ") + "."
        case let .lessFit(power, heartRate):
            return String(
                localized: "Less efficient than at the first ride: \(signed(power)) W at \(beats(heartRate))."
            )
        case .same:
            return String(localized: "About the same as at the first ride.")
        case .tooFew:
            return String(localized: "Ride this unit again to see a trend.")
        }
    }

    static func signed(_ value: Int) -> String {
        value > 0 ? "+\(value)" : value < 0 ? "−\(-value)" : "±0"
    }

    /// "6 beats less heart rate" / "4 beats more heart rate" / "the same heart rate"
    static func beats(_ delta: Int) -> String {
        if delta < 0 { return String(localized: "\(-delta) beats less heart rate") }
        if delta > 0 { return String(localized: "\(delta) beats more heart rate") }
        return String(localized: "the same heart rate")
    }

    static func title(_ metric: RideTrend.Metric) -> String {
        switch metric {
        case .efficiency: return String(localized: "Efficiency")
        case .power: return String(localized: "Power")
        case .heartRate: return String(localized: "Heart rate")
        case .cadence: return String(localized: "Cadence")
        case .decoupling: return String(localized: "Decoupling")
        case .recovery: return String(localized: "HR recovery")
        case .inTarget: return String(localized: "In target")
        case .heartRateDrift: return String(localized: "HR last vs first interval")
        case .rpe: return String(localized: "Felt effort")
        }
    }

    /// `inIntervals`: whether the rides were measured in their intervals, else over the whole
    /// ride (issue #627: imported rides, which have no plan).
    static func explanation(_ metric: RideTrend.Metric, inIntervals: Bool = true) -> String {
        switch metric {
        case .efficiency: return String(localized: "watts per beat")
        case .power, .heartRate, .cadence:
            return inIntervals ? String(localized: "in the intervals") : String(localized: "over the ride")
        case .decoupling: return String(localized: "heart-rate drift")
        case .recovery: return String(localized: "bpm in 1 min")
        case .inTarget: return String(localized: "of the intervals")
        case .heartRateDrift: return String(localized: "bpm")
        case .rpe: return String(localized: "RPE")
        }
    }

    static func color(_ metric: RideTrend.Metric) -> Color {
        switch metric {
        case .efficiency: return CapyTheme.ride
        case .power: return TargetCorridor.Metric.power.tint
        case .heartRate, .recovery, .heartRateDrift: return TargetCorridor.Metric.heartRate.tint
        case .cadence: return TargetCorridor.Metric.cadence.tint
        case .decoupling: return RideZoneStyle.color(5)
        case .inTarget: return CapyTheme.success
        case .rpe: return CapyTheme.muted
        }
    }

    static func value(_ value: Double, _ metric: RideTrend.Metric) -> String {
        switch metric {
        case .efficiency: return String(format: "%.2f", locale: .current, value)
        case .decoupling: return String(format: "%.1f %%", locale: .current, value)
        case .inTarget: return "\(Int(value.rounded())) %"
        default: return "\(Int(value.rounded()))"
        }
    }

    /// The precision a change is shown at.
    static func step(_ metric: RideTrend.Metric) -> Double {
        switch metric {
        case .efficiency: return 0.01
        case .decoupling: return 0.1
        default: return 1
        }
    }

    /// Whether `delta` shows as nothing at its precision ("±0", grey).
    static func isZero(_ delta: Double, _ metric: RideTrend.Metric) -> Bool {
        (delta / step(metric)).rounded() == 0
    }

    static func delta(_ delta: Double, _ metric: RideTrend.Metric) -> String {
        if isZero(delta, metric) { return "±0" }
        switch metric {
        case .efficiency: return String(format: "%+.2f", locale: .current, delta)
        case .power: return String(format: "%+.0f W", delta)
        case .heartRate, .recovery, .heartRateDrift: return String(format: "%+.0f bpm", delta)
        case .cadence: return String(format: "%+.0f rpm", delta)
        case .decoupling: return String(format: "%+.1f %%", locale: .current, delta)
        case .inTarget: return String(format: "%+.0f %%", delta)
        case .rpe: return String(format: "%+.0f", delta)
        }
    }

    static func tint(_ verdict: RideTrend.Verdict) -> Color {
        switch verdict {
        case .better: return CapyTheme.success
        case .worse: return CapyTheme.cautionText
        case .same, .unrated: return CapyTheme.muted
        }
    }
}
