import SwiftUI
import CapybaraTraining
import CapybaraDesignTokens

/// The whole-ride profile (issue #446/#447, design spec §2 row 2): one bar per segment, width ∝
/// duration, height ∝ the segment's target power (its ERG target, else the power range's
/// midpoint; free segments without a target draw at a low fixed height).
///
/// Issue #957: `progress` (seconds into the ride) draws the live strip: every bar in the ride
/// color at its intensity (easy / middle / hard = `ride` at 38 / 68 / 100 %), the ridden part
/// veiled and a fine `ink` rule at the ridden second. `nil` draws the plan view: each bar in its
/// power zone's color when the FTP is known (like the library's strips), else in the ride
/// intensities.
struct RideProfileStrip: View {
    let segments: [RideSegment]
    var progress: Int?
    var height: CGFloat = 30
    /// The zones and intensity bands come from its FTP; without one the bars are judged against
    /// the ride's hardest segment.
    var profile: PowerProfile?
    /// Issue #989: the segment the profile chart reads out; the other bars step back.
    var highlighted: Int?

    var body: some View {
        GeometryReader { proxy in
            let total = max(segments.totalSeconds, 1)
            let spacing = CapyStrip.spacing
            let usable = max(proxy.size.width - spacing * CGFloat(max(segments.count - 1, 0)), 0)
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                    bar(segment)
                        .frame(
                            width: usable * CGFloat(max(segment.seconds, 0)) / CGFloat(total),
                            height: barHeight(segment)
                        )
                        .opacity(RideProfileChartStyle.opacity(index: index, highlighted: highlighted))
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .overlay(alignment: .leading) {
                if let progress {
                    let ridden = riddenWidth(progress, usable: usable, total: total, spacing: spacing)
                    ZStack(alignment: .leading) {
                        // The ridden part sinks back behind a veil of the card's surface.
                        Rectangle()
                            .fill(CapyTheme.surface.opacity(0.45))
                            .frame(width: ridden)
                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                            .fill(CapyTheme.ink)
                            .frame(width: 2, height: height + 6)
                            .offset(x: min(max(ridden - 1, 0), max(proxy.size.width - 2, 0)))
                    }
                    .frame(height: height)
                }
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilitySummary))
    }

    @ViewBuilder
    private func bar(_ segment: RideSegment) -> some View {
        let shape = CapyStrip.barShape
        shape.fill(fill(segment))
            .overlay {
                // Issue #936: a heart-rate hold segment is hatched in the heart-rate colour.
                if segment.holdsHeartRate {
                    RideHoldHatch(color: TargetCorridor.Metric.heartRate.tint.opacity(progress == nil ? 0.9 : 0.6))
                        .clipShape(shape)
                }
            }
    }

    private func fill(_ segment: RideSegment) -> Color {
        if progress == nil, segment.holdsHeartRate {
            return TargetCorridor.Metric.heartRate.tint.opacity(0.25)
        }
        if progress == nil, !powerZones.isEmpty {
            guard let watts = target(segment) else { return RideZoneStyle.color(1) }
            return RideZoneStyle.color(powerZones.last { watts >= $0.lower }?.number ?? 1)
        }
        return CapyTheme.ride.opacity(RideIntensityStyle.opacity(intensity(segment)))
    }

    /// Where the ridden second sits along the bars, gaps included.
    private func riddenWidth(_ progress: Int, usable: CGFloat, total: Int, spacing: CGFloat) -> CGFloat {
        var x: CGFloat = 0
        var start = 0
        for (index, segment) in segments.enumerated() {
            let seconds = max(segment.seconds, 0)
            let width = usable * CGFloat(seconds) / CGFloat(total)
            if progress < start + seconds {
                return x + width * CGFloat(max(progress - start, 0)) / CGFloat(max(seconds, 1))
            }
            x += width + (index < segments.count - 1 ? spacing : 0)
            start += seconds
        }
        return x
    }

    private var powerZones: [TrainingZones.Zone] {
        TrainingZones.powerZones(profile: profile)
    }

    /// Easy, middle or hard (0, 1, 2): from the FTP's intensity bands (issue #849) when known,
    /// else against the ride's hardest segment.
    private func intensity(_ segment: RideSegment) -> Int {
        guard let watts = target(segment) else { return 0 }
        let bands = TrainingZones.powerIntensityZones(profile: profile)
        if !bands.isEmpty {
            return min(max((bands.lastIndex { watts >= $0.lower } ?? 0), 0), 2)
        }
        guard peak > 0 else { return 0 }
        let share = watts / peak
        return share >= 0.9 ? 2 : share >= 0.65 ? 1 : 0
    }

    private var peak: Double {
        Self.hardestTarget(segments)
    }

    private func target(_ segment: RideSegment) -> Double? {
        Self.targetWatts(segment)
    }

    private static func hardestTarget(_ segments: [RideSegment]) -> Double {
        segments.compactMap(targetWatts).max() ?? 1
    }

    private static func targetWatts(_ segment: RideSegment) -> Double? {
        segment.ergTarget.map(Double.init) ?? segment.power?.midpoint
    }

    /// Issue #989: where `watts` sits on the plan strip's height scale, as a share of the height
    /// from the bottom; nil when it lies above the hardest segment or there is nothing to scale by.
    static func level(of watts: Int, in segments: [RideSegment]) -> Double? {
        let hardest = hardestTarget(segments)
        guard hardest > 0, segments.contains(where: { targetWatts($0) != nil }) else { return nil }
        let share = Double(watts) / hardest
        return share > 0 && share <= 1 ? share : nil
    }

    private func barHeight(_ segment: RideSegment) -> CGFloat {
        guard let watts = target(segment), peak > 0 else { return height * 0.35 }
        return max(height * 0.2, height * CGFloat(watts / peak))
    }

    private var accessibilitySummary: String {
        let minutes = Int((Double(segments.totalSeconds) / 60).rounded())
        let profile = String(localized: "Ride profile, \(segments.count) segments, \(minutes) minutes")
        guard segments.contains(where: \.holdsHeartRate) else { return profile }
        return "\(profile), \(String(localized: "with heart-rate hold"))"
    }
}

/// Ride easy / middle / hard as the ride color's strength (design language §2.1, issue #957).
enum RideIntensityStyle {
    /// The opacity of `ride` for intensity 0 (easy), 1 (middle) or 2 (hard).
    static func opacity(_ intensity: Int) -> Double {
        let opacities = ThemePalette.rideIntensityOpacities
        return opacities[min(max(intensity, 0), opacities.count - 1)]
    }
}
