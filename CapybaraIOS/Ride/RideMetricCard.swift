import SwiftUI
import CapybaraTraining

/// One metric card on the ride screen (issue #466, design spec §11): power, heart rate or
/// cadence. Header: coloured symbol, name and source, target text. Middle: the number with its
/// zone chip and status on the left, the last five minutes as a quiet graph with zone bands and
/// the target corridor on the right. Bottom: the slim target bar from #448.
///
/// Display only: the caller owns the `CorridorTracker` (value, state), the history
/// (`RideMetricHistory`) and the zones (`TrainingZones`). Without zones (no power profile) the
/// card shows neither bands nor chip; the graph and the corridor stay.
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
    /// Issue #481: the zone that frames a heart rate without a target, fixed by the caller for
    /// the segment — the value moves out of it, the frame doesn't follow.
    var frameZone: TrainingZones.Zone?
    /// The last five minutes, oldest first (`RideMetricHistory.points`).
    var history: [Double?] = []
    /// Replaces the "On target" status, e.g. "Holding" in ERG.
    var inTargetText: String?
    /// The status without a target, e.g. "76 % HRmax".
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

    /// Without a heart-rate target, the segment's zone (`frameZone`) frames the graph and fills
    /// the bar (in its zone colour on the graph, green on the bar).
    private var zoneFrame: TargetCorridor.Range? {
        guard target == nil, metric == .heartRate, let frameZone else { return nil }
        return TargetCorridor.Range(frameZone.lower, frameZone.upper ?? frameZone.lower * 1.1)
    }

    private var isOffTarget: Bool { state == .below || state == .above }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            HStack(alignment: .center, spacing: CapyTheme.space12) {
                valueColumn
                    .frame(width: 136, alignment: .leading)
                RideMetricGraph(
                    metric: metric, history: history, corridor: target, zoneFrame: zoneFrame,
                    zones: zones, currentZone: zone?.number, frameZone: frameZone?.number
                )
                .frame(height: 86)
            }
            if let band = target ?? zoneFrame {
                RideTargetBar(
                    metric: metric, band: band, value: value, isOffTarget: isOffTarget,
                    bandColor: target == nil ? CapyTheme.success : RideZoneStyle.barBand
                )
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
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(metric.unit)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .opacity(isPaused ? 0.5 : 1)
            if let zone {
                Text(RideZoneStyle.chipText(zone))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(RideZoneStyle.color(zone.number))
                    .lineLimit(1)
                    .padding(.horizontal, CapyTheme.space8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(RideZoneStyle.color(zone.number).opacity(0.16)))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: zone.number)
            }
            if let statusText {
                Text(statusText)
                    .font(.system(size: 14, weight: .semibold))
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
        zones: [TrainingZones.Zone] = [], zone: TrainingZones.Zone? = nil,
        frameZone: TrainingZones.Zone? = nil, history: [Double?] = [],
        inTargetText: String? = nil, noTargetText: String? = nil, isPaused: Bool = false
    ) {
        self.init(
            metric: metric, source: source, target: target, targetSuffix: targetSuffix, value: value,
            state: state, zones: zones, zone: zone, frameZone: frameZone, history: history,
            inTargetText: inTargetText,
            noTargetText: noTargetText, isPaused: isPaused, accessory: { EmptyView() }
        )
    }
}

// MARK: - Graph

/// The card's five-minute graph: zone bands (very faint, the current one breathing), the target
/// corridor with hairlines, the line and the live dot. No background of its own.
struct RideMetricGraph: View {
    let metric: TargetCorridor.Metric
    let history: [Double?]
    let corridor: TargetCorridor.Range?
    /// The current heart-rate zone used as a frame when there is no target.
    let zoneFrame: TargetCorridor.Range?
    let zones: [TrainingZones.Zone]
    let currentZone: Int?
    /// The number of the zone `zoneFrame` shows, for its colour.
    var frameZone: Int?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false
    @State private var drawn: CGFloat = 0
    @State private var pulse = false

    private static let slide = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.35)

    var body: some View {
        let frame = corridor ?? zoneFrame
        let scale = RideMetricHistory.scale(points: history, corridor: frame, minimumSpan: metric.minimumSpan)
        GeometryReader { proxy in
            if let scale {
                let size = proxy.size
                ZStack(alignment: .topLeading) {
                    zoneBands(scale: scale, size: size)
                    if let frame {
                        corridorView(frame, scale: scale, size: size, isZoneFrame: corridor == nil)
                    }
                    linePath(scale: scale, size: size)
                        .trim(from: 0, to: drawn)
                        .stroke(
                            RideZoneStyle.graphLine,
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                        )
                    liveDot(scale: scale, size: size)
                }
            }
        }
        .accessibilityHidden(true)
        .onAppear(perform: startMotion)
        .onChange(of: reduceMotion) { _, _ in startMotion() }
    }

    private func y(_ value: Double, _ scale: ClosedRange<Double>, _ height: CGFloat) -> CGFloat {
        height * (1 - RideMetricHistory.fraction(of: value, in: scale))
    }

    private func zoneBands(scale: ClosedRange<Double>, size: CGSize) -> some View {
        ForEach(zones, id: \.number) { zone in
            let top = y(min(zone.upper ?? scale.upperBound, scale.upperBound), scale, size.height)
            let bottom = y(max(zone.lower, scale.lowerBound), scale, size.height)
            if bottom > top {
                let isCurrent = zone.number == currentZone
                Rectangle()
                    .fill(RideZoneStyle.color(zone.number).opacity(isCurrent ? 0.11 : 0.04))
                    .opacity(isCurrent && breathe ? 0.55 : 1)
                    .frame(width: size.width, height: bottom - top)
                    .offset(y: top)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: currentZone)
            }
        }
    }

    private func corridorView(
        _ range: TargetCorridor.Range, scale: ClosedRange<Double>, size: CGSize, isZoneFrame: Bool
    ) -> some View {
        let top = y(range.upper, scale, size.height)
        let bottom = y(range.lower, scale, size.height)
        let lineColor = isZoneFrame ? RideZoneStyle.color(frameZone ?? 1) : RideZoneStyle.corridorLine
        return ZStack(alignment: .top) {
            Rectangle().fill(isZoneFrame ? Color.clear : RideZoneStyle.corridorFill)
            VStack(spacing: 0) {
                Rectangle().fill(lineColor).frame(height: 0.5)
                Spacer(minLength: 0)
                Rectangle().fill(lineColor).frame(height: 0.5)
            }
        }
        .frame(width: size.width, height: max(1, bottom - top))
        .offset(y: top)
        .animation(reduceMotion ? nil : Self.slide, value: range)
    }

    private func linePath(scale: ClosedRange<Double>, size: CGSize) -> Path {
        Path { path in
            guard history.count > 1 else { return }
            let step = size.width / CGFloat(history.count - 1)
            var penDown = false
            for (index, value) in history.enumerated() {
                guard let value else {
                    penDown = false
                    continue
                }
                let point = CGPoint(x: CGFloat(index) * step, y: y(value, scale, size.height))
                if penDown { path.addLine(to: point) } else { path.move(to: point) }
                penDown = true
            }
        }
    }

    @ViewBuilder
    private func liveDot(scale: ClosedRange<Double>, size: CGSize) -> some View {
        if let last = history.last, let value = last {
            let center = CGPoint(x: size.width, y: y(value, scale, size.height))
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(pulse ? 0 : 0.5), lineWidth: 1)
                    .frame(width: pulse ? 16 : 7, height: pulse ? 16 : 7)
                Circle()
                    .fill(Color.white)
                    .frame(width: 7, height: 7)
            }
            .position(center)
        }
    }

    private func startMotion() {
        guard !reduceMotion else {
            breathe = false
            pulse = false
            drawn = 1
            return
        }
        drawn = 0
        withAnimation(.easeOut(duration: 1.4)) { drawn = 1 }
        // One breath (out and back in) takes 3.2 s.
        withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { breathe = true }
        withAnimation(.easeOut(duration: 2).repeatForever(autoreverses: false)) { pulse = true }
    }
}

// MARK: - Bar

/// The slim target bar under the graph (#448 bar, slimmer): track, target band and marker.
struct RideTargetBar: View {
    let metric: TargetCorridor.Metric
    let band: TargetCorridor.Range
    let value: Double?
    let isOffTarget: Bool
    var bandColor: Color = RideZoneStyle.barBand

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
                    .fill(bandColor.opacity(0.38))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(bandColor.opacity(0.8), lineWidth: 1)
                    )
                    .frame(width: max(width * placement.width, 6), height: 14)
                    .offset(x: width * placement.start)
                    .animation(reduceMotion ? nil : Self.slide, value: band)
                if let marker {
                    Capsule()
                        .fill(isOffTarget ? CapyTheme.accentAlt : Color.primary)
                        .frame(width: 4, height: 20)
                        .offset(x: min(max(width * marker - 2, 0), width - 4))
                        .animation(reduceMotion ? nil : Self.slide, value: marker)
                }
            }
            .frame(height: 20)
        }
        .frame(height: 20)
        .accessibilityHidden(true)
    }
}
