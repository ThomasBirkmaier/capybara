import SwiftUI
import CapybaraTraining

/// How the profile chart marks the segment it reads out (issue #989): that bar stays, the others
/// step back.
enum RideProfileChartStyle {
    static func opacity(index: Int, highlighted: Int?) -> Double {
        guard let highlighted else { return 1 }
        return index == highlighted ? 1 : 0.3
    }
}

/// What the readout box says about one segment: its name and place in the ride above, its
/// duration and targets below.
struct RideSegmentReadout {
    /// "B1 1 an · 10:00–10:30"
    var title: String
    /// "0:30 · 270 W · 90–100 rpm"
    var detail: String

    /// The readout of `segment`, the `index`-th of a ride whose segments last `seconds`;
    /// `detail` defaults to the segment's targets.
    static func make(
        _ segment: RideSegment, index: Int, seconds: [Int], profile: PowerProfile?, extra: String? = nil
    ) -> RideSegmentReadout {
        let name = segment.name.isEmpty ? String(localized: "Segment \(index + 1)") : segment.name
        var title = name
        if let range = RideProfileReadout.timeRange(of: index, seconds: seconds) {
            title += " · \(RideFormat.clock(range.lowerBound))–\(RideFormat.clock(range.upperBound))"
        }
        var detail = RideFormat.segmentLine(segment, profile: profile)
        if let extra, !extra.isEmpty { detail += " · \(extra)" }
        return RideSegmentReadout(title: title, detail: detail)
    }
}

/// A ride's profile as a chart to read (issue #989), in place of the segment table: one bar per
/// segment as the strips draw it, a band above them for the readout box, the ride's length below.
/// Touch the chart and move along it: the box names the segment under the finger from the moment
/// it lands until it lifts. A tap keeps a segment shown; a second tap on it hides it, a tap on
/// another switches. A vertical swipe still scrolls the page. VoiceOver steps through the segments
/// with swipes up and down. `RideProfileReadout` in the package decides what is shown.
struct RideProfileChart<Bars: View>: View {
    /// The bars' shares of the strip's width, and the gap between two bars, as the strip lays
    /// them out.
    let widths: [Double]
    let spacing: CGFloat
    /// The segments' durations, for the ride's length and each segment's place in it.
    let seconds: [Int]
    var barHeight: CGFloat = 140
    /// The FTP's place on the bars' height scale (share from the bottom) and its label, drawn
    /// as a dashed line; nil draws none.
    var ftpLevel: Double?
    var ftpLabel: String?
    /// The bars, with the segment being read out (or nil) passed in.
    let bars: (Int?) -> Bars
    let readout: (Int) -> RideSegmentReadout

    @State private var selection = RideProfileReadout.Selection()
    /// True while a finger touches the chart; resets by itself when it lifts or the scroll view
    /// takes the touch over.
    @GestureState private var isTouching = false
    @ScaledMetric(relativeTo: .footnote) private var bandHeight: CGFloat = 44

    var body: some View {
        let shown = selection.shown.flatMap { widths.indices.contains($0) ? $0 : nil }
        VStack(alignment: .leading, spacing: CapyTheme.space4) {
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .topLeading) {
                    bars(shown)
                        .frame(height: barHeight)
                        .offset(y: bandHeight)
                    ftpLine(width: width)
                    if let shown {
                        marker(shown, width: width)
                    }
                }
                .frame(width: width, height: bandHeight + barHeight, alignment: .topLeading)
                .contentShape(Rectangle())
                // Alongside the page's own scrolling, so a vertical swipe still scrolls it.
                .simultaneousGesture(touch(width: width))
            }
            .frame(height: bandHeight + barHeight)
            axis
        }
        // A touch that ended without `onEnded` was taken over by the scroll view.
        .onChange(of: isTouching) { _, touching in
            if !touching { selection.cancelDrag() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilitySummary))
        .accessibilityValue(Text(shown.map { readoutText($0) } ?? ""))
        .accessibilityHint(Text("Swipe up or down to go through the segments."))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: selection.step(by: 1, count: widths.count)
            case .decrement: selection.step(by: -1, count: widths.count)
            @unknown default: break
            }
        }
    }

    private func segmentIndex(at x: CGFloat, width: CGFloat) -> Int? {
        RideProfileReadout.segmentIndex(
            atX: Double(x), widths: widths, totalWidth: Double(width), spacing: Double(spacing)
        )
    }

    /// One gesture for every touch (#989 follow-up: a separate tap and hold-then-move missed
    /// plain taps on the phone). The segment shows as soon as the finger lands. Until it has moved
    /// `tapSlop` sideways it reads where it landed, so a shaky tap still counts as one; lifting
    /// then keeps or hides that segment, lifting after moving across segments hides the readout.
    private func touch(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isTouching) { _, state, _ in state = true }
            .onChanged { value in
                let x = abs(value.translation.width) < Self.tapSlop ? value.startLocation.x : value.location.x
                if let segment = segmentIndex(at: x, width: width) { selection.drag(to: segment) }
            }
            .onEnded { value in
                // Mostly up or down: a swipe meant to scroll, not a tap.
                let isSwipe = abs(value.translation.height) > Self.tapSlop
                    && abs(value.translation.height) > abs(value.translation.width)
                if isSwipe { selection.cancelDrag() } else { selection.endDrag() }
            }
    }

    /// How far a finger may wander sideways and still count as a tap.
    private static var tapSlop: CGFloat { 8 }

    /// The rule from under the box down through the bar, and the box centred above it, kept
    /// inside the chart.
    private func marker(_ index: Int, width: CGFloat) -> some View {
        let centers = RideProfileReadout.centers(widths: widths, totalWidth: Double(width), spacing: Double(spacing))
        let x = CGFloat(centers.indices.contains(index) ? centers[index] : 0)
        let content = readout(index)
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(CapyTheme.ink.opacity(0.4))
                .frame(width: 1, height: barHeight + 6)
                .offset(x: x - 0.5, y: bandHeight - 6)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: content.title)
                    .foregroundStyle(CapyTheme.muted)
                Text(verbatim: content.detail)
                    .monospacedDigit()
                    .fontWeight(.semibold)
                    .foregroundStyle(CapyTheme.ink)
            }
            .font(.capyCaption)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(CapyTheme.surfaceRaised, in: Self.boxShape)
            .overlay(Self.boxShape.strokeBorder(CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth))
            .alignmentGuide(HorizontalAlignment.leading) { size in
                -min(max(x - size.width / 2, 0), max(width - size.width, 0))
            }
        }
        .frame(width: width, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static var boxShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: CapyTheme.radiusSegment, style: .continuous)
    }

    /// The FTP as a fine dashed line across the bars, labelled at its right end.
    @ViewBuilder
    private func ftpLine(width: CGFloat) -> some View {
        if let ftpLevel, ftpLevel > 0, ftpLevel <= 1 {
            let y = bandHeight + barHeight * CGFloat(1 - ftpLevel)
            Path { path in
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: width, y: y))
            }
            .stroke(CapyTheme.faint, style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))
            .allowsHitTesting(false)
            if let ftpLabel {
                Text(verbatim: ftpLabel)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(CapyTheme.muted)
                    .frame(width: width, alignment: .trailing)
                    .offset(y: y - 16)
                    .allowsHitTesting(false)
            }
        }
    }

    /// The ride's start and length under the bars.
    private var axis: some View {
        HStack {
            Text(verbatim: "0")
            Spacer()
            Text(verbatim: RideFormat.minutes(totalSeconds))
        }
        .font(.caption2)
        .monospacedDigit()
        .foregroundStyle(CapyTheme.muted)
        .accessibilityHidden(true)
    }

    private var totalSeconds: Int {
        seconds.reduce(0) { $0 + max($1, 0) }
    }

    private var accessibilitySummary: String {
        let minutes = Int((Double(totalSeconds) / 60).rounded())
        return String(localized: "Ride profile, \(CountText.segments(widths.count)), \(minutes) minutes")
    }

    private func readoutText(_ index: Int) -> String {
        let content = readout(index)
        return "\(content.title), \(content.detail)"
    }
}

/// The profile chart of a ride day's segments (issue #989): `RideProfileStrip`'s bars, the FTP
/// on their scale, and each segment's targets in the readout.
struct RideDayProfileChart: View {
    let segments: [RideSegment]
    let profile: PowerProfile?
    var barHeight: CGFloat = 140
    /// Draws the dashed FTP line (the ride's page; Today's card leaves it out).
    var showsFTP = true

    var body: some View {
        let seconds = segments.map(\.seconds)
        let ftp = showsFTP ? profile?.watts(for: .threshold) : nil
        RideProfileChart(
            widths: seconds.map { Double(max($0, 0)) },
            spacing: CapyStrip.spacing,
            seconds: seconds,
            barHeight: barHeight,
            ftpLevel: ftp.flatMap { RideProfileStrip.level(of: $0, in: segments) },
            ftpLabel: ftp.map { "FTP \($0) W" },
            bars: { highlighted in
                RideProfileStrip(segments: segments, height: barHeight, profile: profile, highlighted: highlighted)
            },
            readout: { index in
                RideSegmentReadout.make(segments[index], index: index, seconds: seconds, profile: profile)
            }
        )
    }
}

/// The segments one under the other, each with its targets on a line that may wrap: the
/// chart's stand-in at the accessibility sizes (#698), where a readout box can't hold them.
struct RideSegmentList: View {
    let segments: [RideSegment]
    let profile: PowerProfile?
    /// A note per segment after its targets (the library's "92–98 % FTP").
    var extra: (Int) -> String? = { _ in nil }

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space12) {
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                if index > 0 { RideTableSeparator() }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: segment.name)
                        .font(.capyRowTitle.weight(.medium))
                        .foregroundStyle(CapyTheme.ink)
                    Text(verbatim: line(segment, index: index))
                        .font(.capyLabel.monospacedDigit())
                        .foregroundStyle(CapyTheme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func line(_ segment: RideSegment, index: Int) -> String {
        let targets = RideFormat.segmentLine(segment, profile: profile)
        guard let note = extra(index), !note.isEmpty else { return targets }
        return "\(targets) · \(note)"
    }
}

/// The profile chart of a library ride (issue #989): the template's own strip (it needs no
/// profile and keeps short sprints visible), the FTP at 100 % of its 0–150 % scale, and each
/// segment's watts for today with its reference ("92–98 % FTP") in the readout.
struct RideTemplateProfileChart: View {
    let template: RideTemplate
    /// The template's segments resolved with the athlete's profile and today's form.
    let resolved: [RideSegment]
    let profile: PowerProfile?
    var barHeight: CGFloat = 140

    var body: some View {
        let bars = template.strip()
        let seconds = template.segments.map(\.seconds)
        let ftp = profile?.watts(for: .threshold)
        RideProfileChart(
            widths: bars.map(\.width),
            spacing: RideTemplateStrip.spacing(barCount: bars.count),
            seconds: seconds,
            barHeight: barHeight,
            ftpLevel: 100.0 / 150.0,
            ftpLabel: ftp.map { "FTP \($0) W" } ?? "FTP",
            bars: { highlighted in
                RideTemplateStrip(template: template, height: barHeight, highlighted: highlighted)
            },
            readout: { index in
                RideSegmentReadout.make(
                    resolved[index], index: index, seconds: seconds, profile: profile,
                    extra: template.segments[index].power?.text
                )
            }
        )
    }
}
