import SwiftUI
import CapybaraTraining

/// One metric card on the ride screen (issue #466, design spec §11): power, heart rate or
/// cadence. Header: coloured symbol, name and source, status and zone chip. Middle: the number
/// with its target large below it (issue #1144) on the left, a quiet graph on the right (issue
/// #932: power and heart rate as columns over the whole ride, cadence as the spread of the running
/// segment) that grows with the room the screen has. Bottom: the slim target bar from #448.
///
/// Display only: the caller owns the `CorridorTracker` (value, state), the graph
/// (`RideCardGraphModel`) and the zones (`TrainingZones`). Without zones (no power profile) the
/// card shows no chip and its columns in the text colour. Issue #836: with zones, the heart rate's
/// bar sits on a fixed scale of all its zones, so nothing but the marker moves from one segment
/// to the next.
struct RideMetricCard<Accessory: View>: View {
    let metric: TargetCorridor.Metric
    /// "Pedals" / "Trainer"; nil hides the source.
    var source: String?
    /// The planned target; nil = none.
    let target: TargetCorridor.Range?
    /// Replaces the target's range under the value: the one number the trainer holds ("260"), or
    /// "off" without a target.
    var targetText: String?
    /// The smoothed value; nil while there's no signal.
    let value: Double?
    let state: TargetCorridor.State
    /// Every zone of this metric, lowest first; empty without a profile (and always for cadence).
    var zones: [TrainingZones.Zone] = []
    /// The zone the value is in.
    var zone: TrainingZones.Zone?
    /// The graph beside the number (issue #932).
    var graph: RideCardGraphModel = .empty
    /// Replaces the "On target" status, e.g. "Holding" in ERG.
    var inTargetText: String?
    /// The status without a target, e.g. "82 % LTHR".
    var noTargetText: String?
    var isPaused = false
    /// The accessory's ± for VoiceOver (swipe up/down on the card), since the card reads as one
    /// element: true = up. nil = not adjustable.
    var onAdjust: ((Bool) -> Void)?
    /// Sits at the header's right end — the free ride's cadence ± (#464).
    @ViewBuilder var accessory: () -> Accessory

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The graph beside the number: as low as it still reads, and as tall as it still looks calm.
    /// Computed, since a generic type can't store a static.
    private static var graphHeight: ClosedRange<CGFloat> { 72...180 }

    /// The heart rate's fixed zone scale (issue #836); nil for the other metrics and without zones.
    private var fixedScale: ClosedRange<Double>? {
        guard metric == .heartRate else { return nil }
        return TrainingZones.heartRateScale(zones: zones, target: target)
    }

    private var isOffTarget: Bool { state == .below || state == .above }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            HStack(alignment: .center, spacing: CapyTheme.space12) {
                valueColumn
                    .frame(width: 144, alignment: .leading)
                graphView
                    .frame(minHeight: Self.graphHeight.lowerBound, maxHeight: Self.graphHeight.upperBound)
            }
            if let fixedScale {
                RideHeartRateZoneBar(
                    scale: fixedScale, zones: zones, currentZone: zone?.number, target: target,
                    value: value, isOffTarget: isOffTarget
                )
            } else if let target {
                RideTargetBar(
                    metric: metric, band: target, value: value, isOffTarget: isOffTarget, tint: bandColor(target)
                )
            }
        }
        .padding(.vertical, CapyTheme.space12)
        .padding(.horizontal, CapyTheme.cardPadding)
        .capyCardBackground(CapyTheme.surface)
        .overlay(offTargetGlow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .modifier(AdjustableCard(onAdjust: onAdjust))
    }

    @ViewBuilder
    private var graphView: some View {
        switch graph {
        case .columns(let model): RideColumnGraph(model: model)
        case .spread(let model): RideSpreadGraph(model: model)
        case .empty: Color.clear
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: CapyTheme.space8) {
            CapyIconBadge(systemImage: metric.symbol, tint: metric.tint)
            if dynamicTypeSize.isAccessibilitySize {
                // One line would cut the status off (issue #1133).
                VStack(alignment: .leading, spacing: 0) {
                    headerTitle(source)
                    HStack(spacing: CapyTheme.space8) {
                        headerStatus
                        zoneChip(short: true)
                    }
                }
                Spacer(minLength: CapyTheme.space8)
            } else {
                // What doesn't fit goes in this order: the source, the zone's name.
                ViewThatFits(in: .horizontal) {
                    headerLine(source: source, shortZone: false)
                    headerLine(source: nil, shortZone: false)
                    headerLine(source: nil, shortZone: true)
                }
            }
            accessory()
        }
    }

    private func headerLine(source: String?, shortZone: Bool) -> some View {
        HStack(spacing: CapyTheme.space8) {
            headerTitle(source)
            Spacer(minLength: 0)
            headerStatus
            zoneChip(short: shortZone)
        }
    }

    private func headerTitle(_ source: String?) -> some View {
        Text(verbatim: source.map { "\(metric.title) · \($0)" } ?? metric.title)
            .font(.capyLabel)
            .foregroundStyle(CapyTheme.muted)
            .lineLimit(1)
    }

    @ViewBuilder
    private var headerStatus: some View {
        if let statusText {
            Text(statusText)
                .font(.capyCaption.weight(.semibold))
                .foregroundStyle(statusColor)
                .lineLimit(1)
        }
    }

    /// A zone tag (design language §6): `ink` on the zone color at 22 %.
    @ViewBuilder
    private func zoneChip(short: Bool) -> some View {
        if let zone {
            Text(verbatim: short ? "Z\(zone.number)" : RideZoneStyle.chipText(zone))
                .font(.capyTag)
                .foregroundStyle(CapyTheme.ink)
                .lineLimit(1)
                .padding(.horizontal, CapyTheme.space8)
                .padding(.vertical, CapyTheme.space4)
                .capyTagBackground(RideZoneStyle.color(zone.number).opacity(0.22))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: zone.number)
        }
    }

    // MARK: - Value column

    private var valueColumn: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space4) {
            // The live value is a hero number (§3): SF Pro Expanded, its unit small and muted;
            // both follow the text size (review L42, the screen caps it at AX1).
            ValueUnitText(valueText, unit: metric.unit, size: .hero(size: RideTypography.metricSize))
                .capyNumericText()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .opacity(isPaused ? 0.5 : 1)
            if let shownTarget {
                targetLine(shownTarget)
            }
        }
    }

    /// Issue #1144: the target, read at a glance from the saddle.
    private func targetLine(_ target: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space4) {
            Text("Target")
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
            ValueUnitText(target, size: .kpi, emphasis: self.target == nil ? .planned : .done)
                .capyNumericText()
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .opacity(isPaused ? 0.5 : 1)
    }

    private var shownTarget: String? {
        targetText ?? target.map { RideFormat.range($0, unit: "", none: "") }
    }

    private var valueText: String {
        guard let value else { return "—" }
        return value.formatted(.number.precision(.fractionLength(0)))
    }

    private var statusText: String? {
        switch state {
        case .inTarget: return inTargetText ?? String(localized: "On target")
        case .below: return metric.belowHint
        case .above: return metric.aboveHint
        case .noTarget: return value == nil ? nil : noTargetText
        case .noSignal: return String(localized: "No signal")
        }
    }

    private var statusColor: Color {
        switch state {
        case .inTarget: return CapyTheme.success
        case .below, .above: return CapyTheme.cautionText
        case .noTarget, .noSignal: return CapyTheme.muted
        }
    }

    /// The target band's color (issue #957): the zone the target sits in, else the metric's own
    /// color (cadence has no zones).
    private func bandColor(_ target: TargetCorridor.Range) -> Color {
        guard let zone = zones.last(where: { target.midpoint >= $0.lower }) else { return metric.tint }
        return RideZoneStyle.color(zone.number)
    }

    // MARK: - Motion

    /// Off target: a steady caution edge (no glow, #803, #957) and the caution status. Nothing
    /// bobs or blinks: motion only answers an action and never repeats (design language §8).
    private var offTargetGlow: some View {
        RoundedRectangle(cornerRadius: CapyTheme.radiusCard, style: .continuous)
            .strokeBorder(RideZoneStyle.offTarget.opacity(isOffTarget ? 0.7 : 0), lineWidth: 1)
            .allowsHitTesting(false)
    }

    // MARK: - Accessibility

    private var accessibilityText: Text {
        var parts = [metric.title]
        if let value {
            parts.append("\(Int(value.rounded())) \(metric.unit)")
        } else {
            parts.append(String(localized: "No signal"))
        }
        if let zone { parts.append(RideZoneStyle.chipText(zone)) }
        if let target {
            parts.append(String(localized: "target \(Int(target.lower.rounded())) to \(Int(target.upper.rounded()))"))
        }
        if let statusText, state != .noSignal { parts.append(statusText) }
        if let graphText = graph.accessibilityText { parts.append(graphText) }
        return Text(verbatim: parts.joined(separator: ", "))
    }
}

/// Makes the card adjustable for VoiceOver only when it has a ± to offer.
private struct AdjustableCard: ViewModifier {
    let onAdjust: ((Bool) -> Void)?

    func body(content: Content) -> some View {
        if let onAdjust {
            content.accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: onAdjust(true)
                case .decrement: onAdjust(false)
                @unknown default: break
                }
            }
        } else {
            content
        }
    }
}

extension RideMetricCard where Accessory == EmptyView {
    init(
        metric: TargetCorridor.Metric, source: String? = nil, target: TargetCorridor.Range?,
        targetText: String? = nil, value: Double?, state: TargetCorridor.State,
        zones: [TrainingZones.Zone] = [], zone: TrainingZones.Zone? = nil, graph: RideCardGraphModel = .empty,
        inTargetText: String? = nil, noTargetText: String? = nil, isPaused: Bool = false
    ) {
        self.init(
            metric: metric, source: source, target: target, targetText: targetText, value: value,
            state: state, zones: zones, zone: zone, graph: graph,
            inTargetText: inTargetText,
            noTargetText: noTargetText, isPaused: isPaused, accessory: { EmptyView() }
        )
    }
}

// MARK: - Bar

/// The slim target bar under the graph (#448 bar, slimmer): track, target band and marker.
struct RideTargetBar: View {
    let metric: TargetCorridor.Metric
    let band: TargetCorridor.Range
    let value: Double?
    let isOffTarget: Bool
    /// The band's color: the target's zone, else the metric's color.
    var tint: Color = CapyTheme.muted

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let slide = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.35)

    var body: some View {
        let scale = TargetCorridor.Scale(range: band, metric: metric)
        let placement = scale.band(for: band)
        let marker = value.map { scale.fraction(of: $0) }
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                RideBarTrack()
                // Issue #957: the band in its zone's color at 45 %, flat, without an edge.
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(tint.opacity(0.45))
                    .frame(width: max(width * placement.width, 6), height: 8)
                    .offset(x: width * placement.start)
                    .animation(reduceMotion ? nil : Self.slide, value: band)
                if let marker {
                    RideBarMarker(fraction: marker, width: width, isOffTarget: isOffTarget)
                }
            }
            .frame(height: 20)
        }
        .frame(height: 20)
        .accessibilityHidden(true)
    }
}

/// The bar's marker (issue #836): it glides to each new value over about a second, the pace the
/// values come in, so a stream of readings reads as one calm movement instead of jumps.
struct RideBarMarker: View {
    let fraction: Double
    let width: CGFloat
    let isOffTarget: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(isOffTarget ? RideZoneStyle.offTarget : RideZoneStyle.marker)
            .frame(width: 3, height: 16)
            .offset(x: min(max(width * fraction - 1.5, 0), width - 3))
            .animation(reduceMotion ? nil : .smooth(duration: 1), value: fraction)
    }
}

/// The heart rate's bar on its fixed zone scale (issue #836): every zone as a quiet section of
/// the track in its colour, the current one stronger, a planned target outlined on top. Only
/// the marker moves.
struct RideHeartRateZoneBar: View {
    let scale: ClosedRange<Double>
    let zones: [TrainingZones.Zone]
    let currentZone: Int?
    let target: TargetCorridor.Range?
    let value: Double?
    let isOffTarget: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let track = TargetCorridor.Scale(minimum: scale.lowerBound, maximum: scale.upperBound)
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                RideBarTrack()
                ForEach(zones, id: \.number) { zone in
                    let start = track.fraction(of: zone.lower)
                    let end = track.fraction(of: zone.upper ?? scale.upperBound)
                    if end > start {
                        let isCurrent = zone.number == currentZone
                        Rectangle()
                            .fill(RideZoneStyle.color(zone.number).opacity(isCurrent ? 0.6 : 0.22))
                            .frame(width: max(width * (end - start) - 1, 1), height: isCurrent ? 12 : 8)
                            .offset(x: width * start)
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: currentZone)
                    }
                }
                if let target {
                    let band = track.band(for: target)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(CapyTheme.ink.opacity(0.7), lineWidth: 1)
                        .frame(width: max(width * band.width, 6), height: 14)
                        .offset(x: width * band.start)
                }
                if let value {
                    RideBarMarker(fraction: track.fraction(of: value), width: width, isOffTarget: isOffTarget)
                }
            }
            .frame(height: 20)
        }
        .frame(height: 20)
        .accessibilityHidden(true)
    }
}

/// The target bar's track (issue #957): 8 pt of `surfaceRaised` at radius 4.
private struct RideBarTrack: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(RideZoneStyle.barTrack)
            .frame(height: 8)
    }
}
