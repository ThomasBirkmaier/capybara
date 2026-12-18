import SwiftUI
import CapybaraTraining

// The cards of an imported ride's page (issue #593) beside the map and the curves: the
// figures, the bests and the same route. Built from the ride overview's pieces (`CapyCard`,
// `RideStatTile`, `CapyTag`), so they read like the rest of the Ride tab.

/// Distance, moving time, climbing, speed, weighted power, heart rate, cadence and work, three
/// in a row like the ride overview's (four clipped "25.5 km/h"); what the file didn't have is
/// left out. The line below holds the rest. Issue #628: the heart rate's decoupling, and for a
/// ride trained in Capybara its own figures after the others (`extraTiles`: time in target)
/// and a hint under them (the cadence dropped).
struct ActivityFiguresCard: View {
    let summary: ActivityAnalysis.Summary
    var calories: Int?
    var extraTiles: [Tile] = []
    var hint: String?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    struct Tile {
        let title: String
        let value: String
    }

    var body: some View {
        let tiles = self.tiles
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                if !tiles.isEmpty {
                    LazyVGrid(
                        columns: Array(
                            repeating: GridItem(.flexible(), alignment: .topLeading),
                            count: dynamicTypeSize.isAccessibilitySize ? 2 : 3
                        ),
                        alignment: .leading, spacing: CapyTheme.space12
                    ) {
                        ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in
                            RideStatTile(title: tile.title, value: tile.value)
                        }
                    }
                }
                let details = self.details
                if !details.isEmpty {
                    Text(verbatim: details)
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
                if let hint {
                    Label(hint, systemImage: "info.circle")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
        }
    }

    private var tiles: [Tile] {
        var tiles: [Tile] = []
        if let meters = summary.distanceMeters {
            tiles.append(Tile(title: String(localized: "Distance"), value: RideSummaryText.kilometers(meters)))
        }
        if let moving = summary.movingSeconds {
            tiles.append(Tile(
                title: String(localized: "Moving"), value: RideFormat.clock(Int(clampingRounded: moving))
            ))
        } else if summary.elapsedSeconds > 0 {
            tiles.append(Tile(
                title: String(localized: "Elapsed"),
                value: RideFormat.clock(Int(clampingRounded: summary.elapsedSeconds))
            ))
        }
        if let ascent = summary.ascentMeters {
            tiles.append(Tile(title: String(localized: "Climbing"), value: "\(Int(clampingRounded: ascent)) m"))
        }
        if let speed = summary.averageSpeed {
            tiles.append(Tile(
                title: String(localized: "Avg speed"),
                value: (speed * 3.6).formatted(.number.precision(.fractionLength(1))) + " km/h"
            ))
        }
        if let weighted = summary.normalizedPower {
            tiles.append(Tile(title: String(localized: "Weighted"), value: RideSummaryText.watts(weighted)))
        } else if let power = summary.averagePower {
            tiles.append(Tile(title: String(localized: "Avg power"), value: RideSummaryText.watts(power)))
        }
        if let heartRate = summary.averageHeartRate {
            tiles.append(Tile(title: String(localized: "Avg heart rate"), value: RideSummaryText.bpm(heartRate)))
        }
        // Issue #628: how far the heart rate drifted against the power.
        if let decoupling = summary.decouplingPercent {
            tiles.append(Tile(title: String(localized: "Decoupling"), value: RideSummaryText.decoupling(decoupling)))
        }
        if let cadence = summary.averageCadence {
            tiles.append(Tile(title: String(localized: "Avg cadence"), value: RideSummaryText.rpm(cadence)))
        }
        if let work = summary.kilojoules {
            tiles.append(Tile(title: String(localized: "Work"), value: RideSummaryText.kilojoules(work)))
        } else if let calories, calories > 0 {
            tiles.append(Tile(title: String(localized: "Energy"), value: "\(calories) kcal"))
        }
        return tiles + extraTiles
    }

    /// "Elapsed 3:02:11 · Avg 196 W · Max 812 W · Max 178 bpm · IF 0.81"
    private var details: String {
        var parts: [String] = []
        // A ride in Capybara has no pauses: its elapsed time is its moving time (issue #628).
        if let moving = summary.movingSeconds, summary.elapsedSeconds > 0,
           Int(clampingRounded: summary.elapsedSeconds) != Int(clampingRounded: moving) {
            parts.append(String(localized: "Elapsed \(RideFormat.clock(Int(clampingRounded: summary.elapsedSeconds)))"))
        }
        if summary.normalizedPower != nil, let power = summary.averagePower {
            parts.append(String(localized: "Avg \(RideSummaryText.watts(power))"))
        }
        if let power = summary.maxPower {
            parts.append(String(localized: "Max \(RideSummaryText.watts(power))"))
        }
        if let heartRate = summary.maxHeartRate {
            parts.append(String(localized: "Max \(RideSummaryText.bpm(heartRate))"))
        }
        if let intensity = summary.intensityFactor {
            parts.append("IF " + intensity.formatted(.number.precision(.fractionLength(2))))
        }
        return parts.joined(separator: " · ")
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
                            .buttonStyle(.plain)
                    } else {
                        row(ride)
                    }
                }
            }
        }
    }

    private func row(_ ride: ActivityComparisons.Ride) -> some View {
        HStack(spacing: CapyTheme.space12) {
            Text(verbatim: ride.date.formatted(.dateTime.day().month(.abbreviated).year()))
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .frame(minWidth: 96, alignment: .leading)
            Text(verbatim: ride.movingSeconds.map { RideFormat.clock(Int(clampingRounded: $0)) } ?? "—")
                .font(.capyNum)
                .foregroundStyle(CapyTheme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: ride.averagePower.map { RideSummaryText.watts($0) } ?? String(localized: "no power"))
                .font(ride.averagePower == nil ? Font.capyCaption : Font.capyNum)
                .foregroundStyle(ride.averagePower == nil ? CapyTheme.muted : CapyTheme.ink)
            Group {
                if ride.id == current.id {
                    CapyTag(label: String(localized: "this"))
                } else if ride.id == fastestID {
                    CapyTag(label: String(localized: "fastest"), tint: CapyTheme.success)
                } else {
                    Color.clear
                }
            }
            .frame(width: 64, alignment: .trailing)
        }
        .frame(minHeight: opens ? CapyTheme.minTarget : 30)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
