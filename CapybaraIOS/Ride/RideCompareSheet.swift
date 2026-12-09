import SwiftUI
import SwiftData
import CapybaraTraining

/// Two rides of one unit side by side (issue #474, mockup "9 · Compare two rides"): the
/// two rides as chips (the newer solid, the older dashed, each with FTP and form), one chart each
/// for power, heart rate and cadence with both rides on one time axis — lined up by segment so
/// a longer pause doesn't shift the rest —, the intervals as lighter stripes and the target
/// corridor, both averages in the intervals with the change, and one sentence. Issue #486: what
/// both rides were ridden with, side by side, differences highlighted. Issue #627: either ride
/// may be imported; then both lie on one axis second by second, measured over the whole ride.
/// Issue #861: two rides on a route lie over each other by distance, so a climb lies on a climb.
struct RideCompareSheet: View {
    let newerID: UUID
    let olderID: UUID

    @Environment(\.dismiss) private var dismiss
    @Query private var days: [TrainingDay]
    @Query private var activities: [ExternalActivity]
    @Query private var profiles: [AthleteProfile]
    @State private var model: Model?

    /// A ridden day, or an imported ride (issue #627).
    struct Ride {
        let date: Date
        /// The settings it was ridden with; nil for an imported ride.
        let scaling: AppliedRideScaling?
        /// An imported ride's description.
        let note: String
        let summary: RideAnalysis.Summary
        let samples: RideSamples
        /// Its segments in recorded seconds; one span over the whole recording for an imported ride.
        let spans: [RideMetrics.Span]
        let planned: [RideSegment]
        /// An imported ride's distance since the start per second, decimeters; empty without
        /// positions (indoors), where the ride is laid over by time.
        var distance: [Int?] = []
    }

    struct Model {
        let newer: Ride
        let older: Ride
        let pair: RideTrend.Pair
        /// The newer ride's segments, the common axis.
        let axis: [RideMetrics.Span]
        let planned: [RideSegment]
        /// 10-second means on the axis, per metric: (newer, older); by distance, one value per
        /// `RideTrend.distanceStepMeters`, each drawn as ten axis units.
        let series: [TargetCorridor.Metric: ([Int?], [Int?])]
        /// Whether both rides lie over each other by distance (issue #861).
        var byDistance = false
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let model {
                    content(model)
                        .padding(.horizontal, CapyTheme.screenMargin)
                        .padding(.bottom, CapyTheme.sectionGap)
                } else {
                    ContentUnavailableView("Ride not found", systemImage: "bicycle")
                }
            }
            .background(CapyTheme.background)
            .navigationTitle("Compare rides")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear(perform: load)
    }

    /// `wholeRide`: a Capybara ride measured over the whole ride, to stand beside an imported one.
    private func ride(_ id: UUID, profile: PowerProfile?, wholeRide: Bool) -> Ride? {
        if let day = days.first(where: { $0.id == id }) {
            guard let summary = RideAnalysis.summarize(day, profile: profile, wholeRide: wholeRide),
                  let result = day.rideResult else {
                return nil
            }
            return Ride(
                date: RideHistory.riddenAt(day), scaling: day.rideScaling, note: "", summary: summary,
                samples: day.rideSamples ?? RideSamples(), spans: RideAnalysis.spans(result),
                planned: day.effectiveRideSegments
            )
        }
        guard let activity = activities.first(where: { $0.id == id }), let series = activity.series,
              let summary = RideAnalysis.summarize(activity, profile: profile) else { return nil }
        let samples = RideSamples(activitySeries: series)
        return Ride(
            date: activity.startDate, scaling: nil, note: activity.notes, summary: summary, samples: samples,
            spans: [.whole(samples.count)], planned: [],
            distance: series.hasRoute ? series.distance : []
        )
    }

    private func load() {
        let profile = profiles.ownProfile?.powerProfile
        // Segment by segment only between two Capybara rides; with an imported one, which has
        // no plan, both are measured over the whole ride and laid onto each other second by second.
        let bySegment = days.contains { $0.id == newerID } && days.contains { $0.id == olderID }
        guard let newer = ride(newerID, profile: profile, wholeRide: !bySegment),
              let older = ride(olderID, profile: profile, wholeRide: !bySegment) else { return }
        // Two rides outdoors (on one route, issue #861) lie over each other by distance.
        if !bySegment, newer.distance.contains(where: { $0 != nil }), older.distance.contains(where: { $0 != nil }) {
            model = distanceModel(newer: newer, older: older)
            return
        }
        let axis: [RideMetrics.Span] = bySegment
            ? newer.spans : [.whole(max(newer.samples.count, older.samples.count))]
        let olderSpans = bySegment ? older.spans : axis
        let newerSamples = newer.samples
        let olderSamples = older.samples
        func series(_ newerValues: [Int?], _ olderValues: [Int?]) -> ([Int?], [Int?]) {
            (
                RideMetrics.tenSecondMeans(RideTrend.aligned(newerValues, spans: axis, onto: axis)),
                RideMetrics.tenSecondMeans(RideTrend.aligned(olderValues, spans: olderSpans, onto: axis))
            )
        }
        model = Model(
            newer: newer,
            older: older,
            pair: RideTrend.pair(newer: newer.summary, older: older.summary),
            axis: axis,
            planned: bySegment ? newer.planned : [],
            series: [
                .power: series(newerSamples.power, olderSamples.power),
                .heartRate: series(newerSamples.heartRate, olderSamples.heartRate),
                .cadence: series(newerSamples.cadence, olderSamples.cadence)
            ]
        )
    }

    private func distanceModel(newer: Ride, older: Ride) -> Model {
        func series(_ newerValues: [Int?], _ olderValues: [Int?]) -> ([Int?], [Int?]) {
            (
                RideTrend.distanceMeans(newerValues, distance: newer.distance),
                RideTrend.distanceMeans(olderValues, distance: older.distance)
            )
        }
        let all: [TargetCorridor.Metric: ([Int?], [Int?])] = [
            .power: series(newer.samples.power, older.samples.power),
            .heartRate: series(newer.samples.heartRate, older.samples.heartRate),
            .cadence: series(newer.samples.cadence, older.samples.cadence)
        ]
        let steps = all.values.map { max($0.0.count, $0.1.count) }.max() ?? 0
        return Model(
            newer: newer, older: older, pair: RideTrend.pair(newer: newer.summary, older: older.summary),
            axis: [.whole(steps * 10)], planned: [], series: all, byDistance: true
        )
    }

    private func content(_ model: Model) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
            HStack(spacing: CapyTheme.space8) {
                chip(model.newer, isNewer: true)
                chip(model.older, isNewer: false)
            }
            .padding(.top, CapyTheme.space8)
            let settings = RideSettings.compare(newer: model.newer.scaling, older: model.older.scaling)
            if !settings.isEmpty {
                settingsCard(settings, model)
            }
            chart(.power, model, delta: model.pair.power)
            chart(.heartRate, model, delta: model.pair.heartRate)
            chart(.cadence, model, delta: model.pair.cadence)
            Text(sentence(model))
                .font(.capyBody)
                .foregroundStyle(.secondary)
            if model.byDistance {
                Text("Both rides are laid over each other by distance.")
                    .font(.capyCaption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Both rides' settings in two columns, the newer first; a value that differs is set in bold.
    private func settingsCard(_ rows: [RideSettings.Comparison], _ model: Model) -> some View {
        CapyCard(style: .classic) {
            Grid(alignment: .leading, horizontalSpacing: CapyTheme.space12, verticalSpacing: CapyTheme.space8) {
                GridRow {
                    Text("Ridden with")
                    Text(model.newer.date.formatted(.dateTime.day().month(.abbreviated)))
                        .foregroundStyle(CapyTheme.accent)
                    Text(model.older.date.formatted(.dateTime.day().month(.abbreviated)))
                }
                .capyOverline()
                .foregroundStyle(.secondary)
                ForEach(rows, id: \.item) { row in
                    GridRow {
                        Text(row.item.title)
                            .font(.capyCaption)
                            .foregroundStyle(.secondary)
                        settingValue(row.item.text(row.newer), differs: row.differs)
                        settingValue(row.item.text(row.older), differs: row.differs)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func settingValue(_ text: String, differs: Bool) -> some View {
        Text(verbatim: text)
            .font(differs ? Font.capyNum.weight(.bold) : Font.capyNum)
            .foregroundStyle(differs ? Color.primary : Color.secondary)
    }

    private func chip(_ ride: Ride, isNewer: Bool) -> some View {
        var details: [String] = []
        if let ftp = ride.scaling?.profile?.thresholdWatts { details.append("FTP \(ftp) W") }
        let form = ride.scaling?.scaling.overallPercent ?? 0
        if form != 0 { details.append(String(localized: "Form \(PercentFormat.signed(form))")) }
        if let note = RideHistory.noteLine(ride.note) { details.append(note) }
        return VStack(alignment: .leading, spacing: 2) {
            Text(ride.date.formatted(.dateTime.day().month(.abbreviated)))
                .font(.capyLabel)
                .foregroundStyle(isNewer ? CapyTheme.accent : .secondary)
            if !details.isEmpty {
                Text(verbatim: details.joined(separator: " · "))
                    .font(.capyOverline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, CapyTheme.space12)
        .padding(.vertical, CapyTheme.space8)
        .background(
            RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
                .fill(isNewer ? CapyTheme.accent.opacity(0.16) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
                .strokeBorder(
                    isNewer ? CapyTheme.accent : Color.secondary,
                    style: StrokeStyle(lineWidth: 1, dash: isNewer ? [] : [4, 3])
                )
        )
        .accessibilityElement(children: .combine)
    }

    private func chart(
        _ metric: TargetCorridor.Metric, _ model: Model, delta: RideAnalysis.Delta?
    ) -> some View {
        CapyCard(style: .classic) {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                HStack(spacing: CapyTheme.space8) {
                    CapyIconBadge(systemImage: metric.symbol, tint: metric.tint)
                    Text(metric.title)
                        .font(.capyLabel)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if let delta {
                        let values = "\(Int(delta.current.rounded())) / \(Int(delta.previous.rounded()))"
                        Text(verbatim: "\(values) \(metric.unit)")
                            .font(.capyNum)
                        Text(verbatim: RideHistoryText.signed(Int(delta.change.rounded())))
                            .font(.capyCaption.weight(.semibold))
                            .foregroundStyle(tint(metric, delta.change))
                    }
                }
                RideCompareChart(
                    newer: model.series[metric]?.0 ?? [], older: model.series[metric]?.1 ?? [],
                    axis: model.axis, planned: model.planned,
                    intervals: model.planned.isEmpty
                        ? [] : Set(model.newer.summary.blocks.filter(\.isInterval).map(\.index)),
                    metric: metric, byDistance: model.byDistance,
                    newerLabel: model.newer.date.formatted(.dateTime.day().month(.abbreviated)),
                    olderLabel: model.older.date.formatted(.dateTime.day().month(.abbreviated))
                )
                .frame(height: 96)
            }
        }
    }

    /// Green when better, pink when worse; cadence is neither.
    private func tint(_ metric: TargetCorridor.Metric, _ change: Double) -> Color {
        let rounded = Int(change.rounded())
        guard rounded != 0, metric != .cadence else { return .secondary }
        let better = metric == .power ? rounded > 0 : rounded < 0
        return better ? CapyTheme.success : CapyTheme.accentAlt
    }

    private func sentence(_ model: Model) -> String {
        let date = model.older.date.formatted(.dateTime.day().month(.abbreviated))
        guard let power = model.pair.power else { return String(localized: "No power recorded to compare.") }
        let watts = RideHistoryText.signed(Int(power.change.rounded()))
        // A ride without intervals, and every comparison with an imported one, is measured over
        // the whole ride.
        let inIntervals = !model.newer.summary.intervals.isEmpty
        guard let heartRate = model.pair.heartRate else {
            return inIntervals
                ? String(localized: "\(watts) W in the intervals compared with \(date).")
                : String(localized: "\(watts) W over the ride compared with \(date).")
        }
        let beats = RideHistoryText.beats(Int(heartRate.change.rounded()))
        return inIntervals
            ? String(localized: "\(watts) W at \(beats) in the intervals compared with \(date).")
            : String(localized: "\(watts) W at \(beats) over the ride compared with \(date).")
    }
}

/// Both rides on one time axis: the newer solid, the older dashed; the intervals as lighter
/// stripes, the target corridor soft purple with hairlines. The lines draw in once.
struct RideCompareChart: View {
    let newer: [Int?]
    let older: [Int?]
    let axis: [RideMetrics.Span]
    let planned: [RideSegment]
    let intervals: Set<Int>
    let metric: TargetCorridor.Metric
    /// Issue #861: each value is a 100-m step (ten axis units) instead of 10 seconds.
    var byDistance = false
    /// The rides' dates, naming the lines in the readout (issue #865).
    var newerLabel = ""
    var olderLabel = ""

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0

    private var total: Double {
        max(axis.map(\.end).max() ?? 0, Double(max(newer.count, older.count) * 10), 1)
    }

    /// Review re-check (L39): both rides for VoiceOver's chart details and Audio Graph.
    private var audioDescriptor: LineChartAudioDescriptor {
        func points(_ values: [Int?]) -> [(x: Double, y: Double)] {
            guard byDistance else { return LineChartAudioDescriptor.points(values, step: 10) }
            return values.enumerated().compactMap { index, value in
                value.map { (x: Double(index) / 10, y: Double($0)) }
            }
        }
        let (title, unit): (String, String) = switch metric {
        case .power: (String(localized: "Power"), "W")
        case .heartRate: (String(localized: "Heart rate"), "bpm")
        case .cadence: (String(localized: "Cadence"), "rpm")
        }
        return LineChartAudioDescriptor(
            title: title, yTitle: unit,
            series: [
                .init(name: newerLabel.isEmpty ? String(localized: "Newer ride") : newerLabel, points: points(newer)),
                .init(name: olderLabel.isEmpty ? String(localized: "Older ride") : olderLabel, points: points(older))
            ],
            byDistance: byDistance
        )
    }

    private func corridor(_ index: Int) -> TargetCorridor.Range? {
        guard planned.indices.contains(index) else { return nil }
        switch metric {
        case .power: return planned[index].power
        case .heartRate: return planned[index].heartRate
        case .cadence: return planned[index].cadence
        }
    }

    private var scale: (low: Double, high: Double) {
        let values = (newer + older).compactMap { $0 }.map(Double.init)
            + axis.compactMap { corridor($0.index) }.flatMap { [$0.lower, $0.upper] }
        guard let low = values.min(), let high = values.max(), high > low else { return (0, 1) }
        let pad = (high - low) * 0.08
        return (max(0, low - pad), high + pad)
    }

    var body: some View {
        Canvas { context, size in
            let bounds = self.scale
            let span = total
            func x(_ seconds: Double) -> CGFloat { CGFloat(seconds / span) * size.width }
            func y(_ value: Double) -> CGFloat {
                size.height * (1 - CGFloat((value - bounds.low) / (bounds.high - bounds.low)))
            }
            for span in axis {
                let rect = CGRect(
                    x: x(span.start), y: 0, width: max(1, x(span.end) - x(span.start)), height: size.height
                )
                if intervals.contains(span.index) {
                    context.fill(Path(rect), with: .color(Color.white.opacity(0.05)))
                }
                guard let range = corridor(span.index) else { continue }
                let band = CGRect(
                    x: rect.minX, y: y(range.upper), width: rect.width, height: y(range.lower) - y(range.upper)
                )
                context.fill(Path(band), with: .color(RideZoneStyle.corridorFill))
                for edge in [band.minY, band.maxY] {
                    var line = Path()
                    line.move(to: CGPoint(x: band.minX, y: edge))
                    line.addLine(to: CGPoint(x: band.maxX, y: edge))
                    context.stroke(line, with: .color(RideZoneStyle.corridorLine), lineWidth: 0.5)
                }
            }
            draw(older, in: context, x: x, y: y, isOlder: true)
            draw(newer, in: context, x: x, y: y, isOlder: false)
        }
        .mask(alignment: .leading) {
            GeometryReader { proxy in
                Rectangle().frame(width: proxy.size.width * (reduceMotion ? 1 : progress))
            }
        }
        .canvasReadout { fraction in readout(at: fraction) }
        .accessibilityChartDescriptor(audioDescriptor)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.2)) { progress = 1 }
        }
    }

    /// Both rides' values at the finger (issue #865): at the ride time, or at the kilometre when
    /// the rides lie over each other by distance.
    private func readout(at fraction: Double) -> ChartReadoutContent<Double>? {
        let count = max(newer.count, older.count)
        guard let index = ChartReadout.sampleIndex(at: fraction * total, step: 10, count: count) else {
            return nil
        }
        let bounds = scale
        func row(_ series: [Int?], label: String, opacity: Double) -> ChartReadoutRow? {
            guard series.indices.contains(index), let value = series[index] else { return nil }
            let height = 1 - (Double(value) - bounds.low) / (bounds.high - bounds.low)
            return ChartReadoutRow(
                label, "\(value) \(metric.unit)", color: metric.tint.opacity(opacity), y: height
            )
        }
        let title = byDistance
            ? "km " + (Double(index) / 10).formatted(.number.precision(.fractionLength(1)))
            : RideFormat.clock(index * 10)
        let named = !newerLabel.isEmpty && newerLabel != olderLabel
        let rows = [
            row(newer, label: named ? newerLabel : String(localized: "Newer"), opacity: 1),
            row(older, label: named ? olderLabel : String(localized: "Older"), opacity: 0.55)
        ]
        return ChartReadoutContent(
            x: min(1, Double(index * 10 + 5) / total), title: title, rows: rows.compactMap { $0 }
        )
    }

    /// The older ride is drawn dashed and faded, the newer one solid.
    private func draw(
        _ series: [Int?], in context: GraphicsContext, x: (Double) -> CGFloat, y: (Double) -> CGFloat,
        isOlder: Bool
    ) {
        var path = Path()
        var isDrawing = false
        for (index, value) in series.enumerated() {
            guard let value else {
                isDrawing = false
                continue
            }
            let point = CGPoint(x: x(Double(index * 10 + 5)), y: y(Double(value)))
            if isDrawing { path.addLine(to: point) } else { path.move(to: point) }
            isDrawing = true
        }
        context.stroke(
            path, with: .color(metric.tint.opacity(isOlder ? 0.55 : 1)),
            style: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: isOlder ? [4, 3] : [])
        )
    }
}
