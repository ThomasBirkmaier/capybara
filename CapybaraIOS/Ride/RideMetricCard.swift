import SwiftUI
import CapybaraTraining

/// One metric card on the ride screen (issue #466, design spec §11): power, heart rate or
/// cadence. Header: coloured symbol, name and source, target text. Middle: the number with its
/// zone chip and status on the left, a quiet graph on the right (issue #932: power and heart rate
/// as columns over the whole ride, cadence as the spread of the running segment). Bottom: the
/// slim target bar from #448.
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
    /// Replaces the default "Target 250–270 W" (e.g. "· ERG 260", "· from plan").
    var targetSuffix: String?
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
    /// Sits right of the target text in the header — the free ride's cadence ± (#464).
    @ViewBuilder var accessory: () -> Accessory

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glow = false
    @State private var bob = false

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
                    .frame(width: 136, alignment: .leading)
                graphView
                    .frame(height: 86)
            }
            if let fixedScale {
                RideHeartRateZoneBar(
                    scale: fixedScale, zones: zones, currentZone: zone?.number, target: target,
                    value: value, isOffTarget: isOffTarget
                )
            } else if let target {
                RideTargetBar(metric: metric, band: target, value: value, isOffTarget: isOffTarget)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, CapyTheme.cardPadding)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(CapyTheme.surface))
        .overlay(offTargetGlow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .modifier(AdjustableCard(onAdjust: onAdjust))
        .onChange(of: isOffTarget, initial: true) { _, off in startPulses(off) }
        .onChange(of: reduceMotion) { _, _ in startPulses(isOffTarget) }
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
            titleText
                .font(.capyLabel)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: CapyTheme.space8)
            if let targetText {
                Text(targetText)
                    .font(.capyCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            accessory()
        }
    }

    private var titleText: Text {
        guard let source else { return Text(metric.title) }
        return Text(verbatim: "\(metric.title) · \(source)")
    }

    private var targetText: String? {
        guard let target else { return nil }
        let lower = Int(target.lower.rounded())
        let upper = Int(target.upper.rounded())
        let base = String(localized: "Target \(lower)–\(upper) \(metric.unit)")
        guard let targetSuffix else { return base }
        return "\(base) · \(targetSuffix)"
    }

    // MARK: - Value column

    private var valueColumn: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space4) {
            HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space4) {
                Text(valueText)
                    .font(.system(size: 40, weight: .heavy, design: .rounded).monospacedDigit())
                    .capyNumericText()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                // Review L42: the small labels follow the text size (the screen caps it at AX1).
                Text(metric.unit)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .opacity(isPaused ? 0.5 : 1)
            if let zone {
                Text(RideZoneStyle.chipText(zone))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RideZoneStyle.color(zone.number))
                    .lineLimit(1)
                    .padding(.horizontal, CapyTheme.space8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(RideZoneStyle.color(zone.number).opacity(0.16)))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: zone.number)
            }
            if let statusText {
                Text(statusText)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(statusColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .offset(y: isOffTarget && bob ? -3 : 0)
            }
        }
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
        case .below, .above: return CapyTheme.accentAlt
        case .noTarget, .noSignal: return .secondary
        }
    }

    // MARK: - Motion

    /// Off target: the inner border glows pink, the status arrow bobs. Quiet, never blinking;
    /// nothing moves under Reduce Motion, the pink status stays.
    private var offTargetGlow: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(
                CapyTheme.accentAlt.opacity(isOffTarget ? (glow ? 0.55 : 0.12) : 0),
                lineWidth: glow ? 1.5 : 1
            )
            .allowsHitTesting(false)
    }

    private func startPulses(_ off: Bool) {
        guard off, !reduceMotion else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                glow = off && reduceMotion
                bob = false
            }
            return
        }
        glow = false
        bob = false
        withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { glow = true }
        withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { bob = true }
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
        targetSuffix: String? = nil, value: Double?, state: TargetCorridor.State,
        zones: [TrainingZones.Zone] = [], zone: TrainingZones.Zone? = nil, graph: RideCardGraphModel = .empty,
        inTargetText: String? = nil, noTargetText: String? = nil, isPaused: Bool = false
    ) {
        self.init(
            metric: metric, source: source, target: target, targetSuffix: targetSuffix, value: value,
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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let slide = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.35)

    var body: some View {
        let scale = TargetCorridor.Scale(range: band, metric: metric)
        let placement = scale.band(for: band)
        let marker = value.map { scale.fraction(of: $0) }
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(RideZoneStyle.barTrack)
                    .frame(height: 6)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(RideZoneStyle.barBand.opacity(0.38))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(RideZoneStyle.barBand.opacity(0.8), lineWidth: 1)
                    )
                    .frame(width: max(width * placement.width, 6), height: 14)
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
        Capsule()
            .fill(isOffTarget ? CapyTheme.accentAlt : Color.primary)
            .frame(width: 4, height: 20)
            .offset(x: min(max(width * fraction - 2, 0), width - 4))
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
                Capsule()
                    .fill(RideZoneStyle.barTrack)
                    .frame(height: 6)
                ForEach(zones, id: \.number) { zone in
                    let start = track.fraction(of: zone.lower)
                    let end = track.fraction(of: zone.upper ?? scale.upperBound)
                    if end > start {
                        let isCurrent = zone.number == currentZone
                        Rectangle()
                            .fill(RideZoneStyle.color(zone.number).opacity(isCurrent ? 0.6 : 0.22))
                            .frame(width: max(width * (end - start) - 1, 1), height: isCurrent ? 10 : 6)
                            .offset(x: width * start)
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: currentZone)
                    }
                }
                if let target {
                    let band = track.band(for: target)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(RideZoneStyle.barBand.opacity(0.8), lineWidth: 1)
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
