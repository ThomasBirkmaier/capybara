import SwiftUI
import CapybaraTraining

/// The whole-ride profile (issue #446/#447, design spec §2 row 2): one bar per segment, width ∝
/// duration, height ∝ the segment's target power (its ERG target, else the power range's
/// midpoint; free segments without a target draw at a low fixed height).
///
/// `progress` (seconds into the ride) colours finished segments accent, fills the current one up
/// to the elapsed point and leaves upcoming ones raised-grey. `nil` draws the plan view: every
/// bar accent, hard (≥ 90 % of the highest target) segments full strength.
struct RideProfileStrip: View {
    let segments: [RideSegment]
    var progress: Int?
    var height: CGFloat = 30

    var body: some View {
        GeometryReader { proxy in
            let total = max(segments.totalSeconds, 1)
            let spacing = CapyStrip.spacing
            let usable = max(proxy.size.width - spacing * CGFloat(max(segments.count - 1, 0)), 0)
            let offsets = segments.startOffsets
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                    bar(segment, start: offsets[index])
                        .frame(
                            width: usable * CGFloat(max(segment.seconds, 0)) / CGFloat(total),
                            height: barHeight(segment)
                        )
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilitySummary))
    }

    @ViewBuilder
    private func bar(_ segment: RideSegment, start: Int) -> some View {
        fill(segment, start: start)
            .overlay {
                // Issue #936: a heart-rate hold segment is hatched in the heart-rate colour.
                if segment.holdsHeartRate {
                    RideHoldHatch(color: TargetCorridor.Metric.heartRate.tint.opacity(progress == nil ? 0.9 : 0.6))
                        .clipShape(CapyStrip.barShape)
                }
            }
    }

    @ViewBuilder
    private func fill(_ segment: RideSegment, start: Int) -> some View {
        let shape = CapyStrip.barShape
        if let progress {
            let end = start + max(segment.seconds, 0)
            if progress >= end {
                shape.fill(CapyStrip.doneFill)
            } else if progress <= start {
                shape.fill(CapyStrip.openFill)
            } else {
                let fraction = CGFloat(progress - start) / CGFloat(max(segment.seconds, 1))
                shape.fill(CapyStrip.openFill)
                    .overlay(alignment: .leading) {
                        GeometryReader { proxy in
                            Rectangle().fill(CapyStrip.currentFill)
                                .frame(width: proxy.size.width * fraction)
                        }
                    }
                    .clipShape(shape)
            }
        } else if segment.holdsHeartRate {
            shape.fill(TargetCorridor.Metric.heartRate.tint.opacity(0.25))
        } else {
            shape.fill(isHard(segment) ? CapyTheme.accent : CapyTheme.accent.opacity(0.45))
        }
    }

    private var peak: Double {
        segments.compactMap(target).max() ?? 1
    }

    private func target(_ segment: RideSegment) -> Double? {
        segment.ergTarget.map(Double.init) ?? segment.power?.midpoint
    }

    private func barHeight(_ segment: RideSegment) -> CGFloat {
        guard let watts = target(segment), peak > 0 else { return height * 0.35 }
        return max(height * 0.2, height * CGFloat(watts / peak))
    }

    private func isHard(_ segment: RideSegment) -> Bool {
        guard let watts = target(segment) else { return false }
        return watts >= peak * 0.9
    }

    private var accessibilitySummary: String {
        let minutes = Int((Double(segments.totalSeconds) / 60).rounded())
        let profile = String(localized: "Ride profile, \(segments.count) segments, \(minutes) minutes")
        guard segments.contains(where: \.holdsHeartRate) else { return profile }
        return "\(profile), \(String(localized: "with heart-rate hold"))"
    }
}
