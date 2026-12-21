import SwiftUI
import CapybaraTraining

/// How an earlier block went, as a small ring at the end of its row (issue #997): from twelve
/// o'clock clockwise the strength sessions trained, the rides trained, the sessions missed and
/// those skipped, each as long as its count, in the colors of Today's week row; the sessions
/// still to come leave the track empty. With "Differentiate Without Color" the missed share is
/// dashed. The row reads the figures to VoiceOver, so the ring is hidden from it.
struct BlockOutcomeRing: View {
    let counts: BlockOutcome.Counts

    @ScaledMetric(relativeTo: .body) private var diameter: CGFloat = 24
    @ScaledMetric(relativeTo: .body) private var lineWidth: CGFloat = 3.5
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    private struct Segment {
        var from: CGFloat
        var to: CGFloat
        var color: Color
        var dashed: Bool
    }

    private var segments: [Segment] {
        let total = counts.total
        guard total > 0 else { return [] }
        let parts = [
            Segment(from: 0, to: CGFloat(counts.strengthDone), color: CapyTheme.strength, dashed: false),
            Segment(from: 0, to: CGFloat(counts.ridesDone), color: CapyTheme.ride, dashed: false),
            Segment(from: 0, to: CGFloat(counts.missed), color: CapyTheme.caution, dashed: differentiateWithoutColor),
            Segment(from: 0, to: CGFloat(counts.skipped), color: CapyTheme.faint, dashed: false)
        ].filter { $0.to > 0 }
        // A fine gap between neighbours, only where there are neighbours.
        let gap: CGFloat = parts.count > 1 || counts.open > 0 ? 0.012 : 0
        var start: CGFloat = 0
        var result: [Segment] = []
        // Each part arrives with its count in `to`; it leaves as its stretch of the ring.
        for part in parts {
            let length = part.to / CGFloat(total)
            result.append(Segment(
                from: start, to: start + max(length - gap, length / 2), color: part.color, dashed: part.dashed
            ))
            start += length
        }
        return result
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(CapyTheme.surfaceRaised, lineWidth: lineWidth)
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                Circle()
                    .trim(from: segment.from, to: segment.to)
                    .stroke(
                        segment.color,
                        style: StrokeStyle(
                            lineWidth: lineWidth, lineCap: .butt,
                            dash: segment.dashed ? [lineWidth * 0.8, lineWidth * 0.6] : []
                        )
                    )
                    .rotationEffect(.degrees(-90))
            }
        }
        .padding(lineWidth / 2)
        .frame(width: diameter + lineWidth, height: diameter + lineWidth)
        .accessibilityHidden(true)
    }
}

extension BlockOutcome.Counts {
    /// "13 strength, 4 rides, 2 missed, 1 skipped, 3 planned" for VoiceOver; shares at zero are
    /// left out.
    var accessibilityText: String {
        var parts: [String] = []
        if strengthDone > 0 { parts.append(String(localized: "^[\(strengthDone) strength session](inflect: true)")) }
        if ridesDone > 0 { parts.append(String(localized: "^[\(ridesDone) ride](inflect: true)")) }
        if missed > 0 { parts.append(String(localized: "\(missed) missed")) }
        if skipped > 0 { parts.append(String(localized: "\(skipped) skipped")) }
        if open > 0 { parts.append(String(localized: "\(open) planned")) }
        return parts.joined(separator: ", ")
    }
}
