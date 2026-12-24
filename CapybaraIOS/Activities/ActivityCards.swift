import SwiftUI
import CapybaraTraining

// The cards of an imported ride's page (issue #593) beside the map and the curves: the
// figures, the bests and the same route. Built from the ride overview's pieces (`CapyCard`,
// `CapyFigure`, `CapyTag`), so they read like the rest of the Ride tab.

/// The figures of a ride's page. Issue #1094: three figures that fit the ride stand large
/// (`RideFigureLayout`: a ride against a plan leads with time in target, weighted power and heart
/// rate; a ride outside with a route with distance, time and climbing; any other ride with power,
/// time and heart rate), and every other figure follows as a quiet two-column list, so nothing
/// drops out. What the file or the recording didn't have is left out. A ride trained in Capybara
/// adds its time in target and cadence in target, and a hint under them (the cadence dropped).
struct ActivityFiguresCard: View {
    let summary: ActivityAnalysis.Summary
    var calories: Int?
    /// The share of the time in the planned power target; nil without a plan.
    var inTarget: Double?
    /// The share of the time in the planned cadence target; nil without one.
    var cadenceInTarget: Double?
    /// Whether the ride has a route on the map.
    var hasRoute = false
    var hint: String?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let values = self.values
        let available = Set(values.keys)
        let lead = RideFigureLayout.lead(
            RideFigureLayout.kind(hasTimeInTarget: inTarget != nil, hasRoute: hasRoute), available: available
        )
        let rest = RideFigureLayout.rest(available: available, lead: lead)
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                if !lead.isEmpty {
                    leadRow(lead, values: values)
                }
                if !rest.isEmpty {
                    if !lead.isEmpty {
                        CapyRowDivider(insidePaddedCard: true)
                    }
                    restList(rest, values: values)
                }
                if let hint {
                    Label(hint, systemImage: "info.circle")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
        }
    }

    /// The three figures side by side, two and one at the accessibility sizes.
    private func leadRow(_ lead: [RideFigureLayout.Figure], values: [RideFigureLayout.Figure: Value]) -> some View {
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), alignment: .topLeading),
                count: dynamicTypeSize.isAccessibilitySize ? 2 : RideFigureLayout.leadCount
            ),
            alignment: .leading, spacing: CapyTheme.space12
        ) {
            ForEach(lead, id: \.self) { figure in
                if let value = values[figure] {
                    VStack(alignment: .leading, spacing: 2) {
                        ValueUnitText(formatted: value.text, size: .kpi, tint: value.tint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(value.title)
                            .font(.capyCaption)
                            .foregroundStyle(CapyTheme.muted)
                            .capySingleLine(wrapsTo: 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// Every other figure as a row of title and value, two columns, one at the accessibility sizes.
    private func restList(_ rest: [RideFigureLayout.Figure], values: [RideFigureLayout.Figure: Value]) -> some View {
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), spacing: CapyTheme.space24, alignment: .leading),
                count: dynamicTypeSize.isAccessibilitySize ? 1 : 2
            ),
            alignment: .leading, spacing: CapyTheme.space8
        ) {
            ForEach(rest, id: \.self) { figure in
                if let value = values[figure] {
                    HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                        Text(value.title)
                            .font(.capyCaption)
                            .foregroundStyle(CapyTheme.muted)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                        Text(verbatim: value.text)
                            .font(.capyCaption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(value.tint ?? CapyTheme.ink)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// One figure's title, value and, for the time in target, its color.
    struct Value {
        let title: String
        let text: String
        var tint: Color?
    }

    /// Every figure the ride has, by kind.
    private var values: [RideFigureLayout.Figure: Value] {
        var values: [RideFigureLayout.Figure: Value] = [:]
        if let moving = summary.movingSeconds {
            values[.time] = Value(
                title: String(localized: "Moving"), text: RideFormat.clock(Int(clampingRounded: moving))
            )
            // A ride in Capybara has no pauses: its elapsed time is its moving time (issue #628).
            if summary.elapsedSeconds > 0,
               Int(clampingRounded: summary.elapsedSeconds) != Int(clampingRounded: moving) {
                values[.elapsed] = Value(
                    title: String(localized: "Elapsed"),
                    text: RideFormat.clock(Int(clampingRounded: summary.elapsedSeconds))
                )
            }
        } else if summary.elapsedSeconds > 0 {
            values[.time] = Value(
                title: String(localized: "Elapsed"),
                text: RideFormat.clock(Int(clampingRounded: summary.elapsedSeconds))
            )
        }
        if let meters = summary.distanceMeters {
            values[.distance] = Value(title: String(localized: "Distance"), text: RideSummaryText.kilometers(meters))
        }
        if let ascent = summary.ascentMeters {
            values[.climbing] = Value(title: String(localized: "Climbing"), text: "\(Int(clampingRounded: ascent)) m")
        }
        if let speed = summary.averageSpeed {
            values[.speed] = Value(
                title: String(localized: "Avg speed"),
                text: (speed * 3.6).formatted(.number.precision(.fractionLength(1))) + " km/h"
            )
        }
        if let weighted = summary.normalizedPower {
            values[.weightedPower] = Value(title: String(localized: "Weighted"), text: RideSummaryText.watts(weighted))
        }
        if let power = summary.averagePower {
            values[.averagePower] = Value(title: String(localized: "Avg power"), text: RideSummaryText.watts(power))
        }
        if let power = summary.maxPower {
            values[.maxPower] = Value(title: String(localized: "Max power"), text: RideSummaryText.watts(power))
        }
        if let heartRate = summary.averageHeartRate {
            values[.heartRate] = Value(title: String(localized: "Avg heart rate"), text: RideSummaryText.bpm(heartRate))
        }
        if let heartRate = summary.maxHeartRate {
            values[.maxHeartRate] = Value(
                title: String(localized: "Max heart rate"), text: RideSummaryText.bpm(heartRate)
            )
        }
        if let cadence = summary.averageCadence {
            values[.cadence] = Value(title: String(localized: "Avg cadence"), text: RideSummaryText.rpm(cadence))
        }
        // Issue #628: how far the heart rate drifted against the power.
        if let decoupling = summary.decouplingPercent {
            values[.decoupling] = Value(
                title: String(localized: "Decoupling"), text: RideSummaryText.decoupling(decoupling)
            )
        }
        if let inTarget {
            // Issue #1059: green from the share an interval counts as in target.
            values[.inTarget] = Value(
                title: String(localized: "In target"), text: RideSummaryText.percent(inTarget),
                tint: inTarget >= RideAnalysis.inTargetShare ? CapyTheme.success : nil
            )
        }
        if let cadenceInTarget {
            values[.cadenceInTarget] = Value(
                title: String(localized: "Cadence in target"), text: RideSummaryText.percent(cadenceInTarget)
            )
        }
        if let work = summary.kilojoules {
            values[.work] = Value(title: String(localized: "Work"), text: RideSummaryText.kilojoules(work))
        } else if let calories, calories > 0 {
            values[.work] = Value(title: String(localized: "Energy"), text: "\(calories) kcal")
        }
        if let intensity = summary.intensityFactor {
            values[.intensity] = Value(
                title: String(localized: "Intensity (IF)"),
                text: intensity.formatted(.number.precision(.fractionLength(2)))
            )
        }
        return values
    }
}

/// The ride's best power over 5 s, 1 min, 5 min and 20 min. Each bar is the share of the best
/// of all rides for that window; a tag names a best so far or the best since a while.
struct ActivityBestsCard: View {
    let bests: RideBests.Bests
    let notes: [Int: ActivityComparisons.BestNote]
    /// The best of every ride per window; the bar fills to it.
    let top: [Int: Int]

    /// The window names' column; grows with the type size so "20 min" stays on one line.
    @ScaledMetric(relativeTo: .caption) private var nameWidth: CGFloat = 48

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                Text("Bests in this ride")
                    .font(.capyCardTitle)
                    .foregroundStyle(CapyTheme.ink)
                ForEach(RideBests.windows, id: \.self) { window in
                    if let watts = bests.power(window: window) {
                        row(window: window, watts: watts)
                    }
                }
                let tags = RideBests.windows.compactMap { window in notes[window].map { (window, $0) } }
                if !tags.isEmpty {
                    FlowTags(tags: tags.map { Self.tag(window: $0.0, note: $0.1) })
                }
            }
        }
    }

    private func row(window: Int, watts: Int) -> some View {
        let best = max(top[window] ?? watts, watts)
        let share = best > 0 ? Double(watts) / Double(best) : 0
        return HStack(spacing: CapyTheme.space12) {
            Text(verbatim: Self.windowName(window))
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .lineLimit(1)
                .frame(width: nameWidth, alignment: .leading)
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(RideZoneStyle.barTrack)
                .frame(height: 6)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        // Issue #957: ride data in the ride color.
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(CapyTheme.ride)
                            .frame(width: proxy.size.width * CGFloat(min(1, max(0, share))))
                    }
                }
            ValueUnitText("\(watts)", unit: TargetCorridor.Metric.power.unit)
                .frame(minWidth: 64, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(Self.windowName(window)): \(watts) W"))
    }

    static func windowName(_ window: Int) -> String {
        window < 60 ? "\(window) s" : "\(window / 60) min"
    }

    /// "5 min: best so far", "20 min: best since May 2025".
    static func tag(window: Int, note: ActivityComparisons.BestNote) -> String {
        let name = windowName(window)
        switch note {
        case .bestSoFar:
            return String(localized: "\(name): best so far")
        case .bestSince(let date):
            let since = date.formatted(.dateTime.month(.abbreviated).year())
            return String(localized: "\(name): best since \(since)")
        }
    }
}

/// Green tags side by side, wrapping onto a new line when the row is full.
private struct FlowTags: View {
    let tags: [String]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: CapyTheme.space8) {
                ForEach(tags, id: \.self) { CapyTag(label: $0, tint: CapyTheme.success) }
            }
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                ForEach(tags, id: \.self) { CapyTag(label: $0, tint: CapyTheme.success) }
            }
        }
    }
}

/// This ride and the earlier ones on the same route (`ActivityComparisons.sameRoute`), newest
/// first: date, moving time, average power; the fastest is marked.
struct ActivitySameRouteCard: View {
    let current: ActivityComparisons.Ride
    let others: [ActivityComparisons.Ride]
    /// Whether a row opens that ride.
    var opens = false
    let onOpen: (UUID) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// At most this many rows, this ride included.
    private static let maxRows = 6

    private var rows: [ActivityComparisons.Ride] {
        Array(([current] + others).sorted { $0.date > $1.date }.prefix(Self.maxRows))
    }

    private var fastestID: UUID? {
        ([current] + others).filter { ($0.movingSeconds ?? 0) > 0 }
            .min { ($0.movingSeconds ?? 0) < ($1.movingSeconds ?? 0) }?.id
    }

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                HStack {
                    Text("Same route")
                        .font(.capyCardTitle)
                        .foregroundStyle(CapyTheme.ink)
                    Spacer()
                    Text("\(others.count + 1) rides")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, ride in
                    if index > 0 { RideTableSeparator() }
                    if opens, ride.id != current.id {
                        Button { onOpen(ride.id) } label: { row(ride) }
                            .buttonStyle(.capyPress)
                    } else {
                        row(ride)
                    }
                }
            }
        }
    }

    /// Date, moving time, power and tag in columns; in two lines at the accessibility sizes.
    private func row(_ ride: ActivityComparisons.Ride) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: CapyTheme.space8) {
                        date(of: ride)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        tag(of: ride)
                    }
                    HStack(spacing: CapyTheme.space8) {
                        movingTime(of: ride)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        power(of: ride)
                    }
                }
                .padding(.vertical, CapyTheme.space4)
            } else {
                HStack(spacing: CapyTheme.space12) {
                    date(of: ride)
                        .frame(minWidth: 96, alignment: .leading)
                    movingTime(of: ride)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    power(of: ride)
                    // Holds the column where a ride has no tag.
                    ZStack(alignment: .trailing) {
                        Color.clear.frame(height: 1)
                        tag(of: ride)
                    }
                    .frame(width: 64)
                }
            }
        }
        .frame(minHeight: opens ? CapyTheme.minTarget : 30)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func date(of ride: ActivityComparisons.Ride) -> some View {
        Text(verbatim: ride.date.formatted(.dateTime.day().month(.abbreviated).year()))
            .font(.capyCaption)
            .foregroundStyle(CapyTheme.muted)
    }

    private func movingTime(of ride: ActivityComparisons.Ride) -> some View {
        Text(verbatim: ride.movingSeconds.map { RideFormat.clock(Int(clampingRounded: $0)) } ?? "—")
            .font(.capyNum)
            .foregroundStyle(CapyTheme.ink)
    }

    private func power(of ride: ActivityComparisons.Ride) -> some View {
        Text(verbatim: ride.averagePower.map { RideSummaryText.watts($0) } ?? String(localized: "no power"))
            .font(ride.averagePower == nil ? Font.capyCaption : Font.capyNum)
            .foregroundStyle(ride.averagePower == nil ? CapyTheme.muted : CapyTheme.ink)
    }

    @ViewBuilder
    private func tag(of ride: ActivityComparisons.Ride) -> some View {
        if ride.id == current.id {
            CapyTag(label: String(localized: "this"))
        } else if ride.id == fastestID {
            CapyTag(label: String(localized: "fastest"), tint: CapyTheme.success)
        }
    }
}
