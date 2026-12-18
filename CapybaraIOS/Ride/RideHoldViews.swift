import SwiftUI
import CapybaraTraining

/// Texts of the heart-rate hold (issue #936): a segment whose trainer target follows the heart
/// rate instead of a fixed number of watts.
enum RideHoldText {
    /// `text` in `color` with its "♥" in the heart-rate red: the red is too light to read as text
    /// (under 4.5:1 on a light card), so only the glyph carries it.
    static func heartTinted(_ text: String, color: Color) -> AttributedString {
        var attributed = AttributedString(text)
        attributed.foregroundColor = color
        if let heart = attributed.range(of: "♥") {
            attributed[heart].foregroundColor = CapyTheme.heartRate
        }
        return attributed
    }

    /// "♥ Heart-rate hold 40 min" — the day's chip; nil without a hold segment.
    static func chip(_ segments: [RideSegment]) -> String? {
        let seconds = HeartRateHold.holdSeconds(segments)
        guard seconds > 0 else { return nil }
        return String(localized: "♥ Heart-rate hold \(RideFormat.minutes(seconds))")
    }

    /// "♥ hold · start 125 W" — under the segment's name.
    static func startLine(_ segment: RideSegment) -> String {
        guard let start = segment.ergTarget else { return String(localized: "♥ hold") }
        return String(localized: "♥ hold · start \(start) W")
    }

    /// "♥ 76–81 %" — the band in % of the LTHR; nil without one.
    static func percentBand(_ segment: RideSegment, profile: PowerProfile?) -> String? {
        guard let band = segment.heartRate,
              let percent = HeartRateHold.percentOfThreshold(band, profile: profile)
        else { return nil }
        return "♥ \(RideFormat.range(percent, unit: "%", none: ""))"
    }

    /// "124–132 bpm".
    static func bpmBand(_ segment: RideSegment) -> String {
        RideFormat.range(segment.heartRate, unit: TargetCorridor.Metric.heartRate.unit, none: "")
    }

    /// "Next: Endurance · 40:00 · ♥ heart-rate hold" — the live ride's next segment.
    static func nextLine(_ next: RideSegment) -> String {
        let line = String(localized: "Next: \(next.name) · \(RideFormat.clock(next.seconds))")
        return next.holdsHeartRate ? "\(line) · \(String(localized: "♥ heart-rate hold"))" : line
    }

    /// The plan's footnote under the table.
    static let footnote = String(localized: """
        ♥ The trainer follows your heart rate here: from minute 8 it lowers the watts by 5 W when \
        the heart rate heads above the band and raises them when it stays below, at most to 75 % \
        of your FTP. You can switch it off during the ride.
        """)

    /// A library template with a hold, for an athlete without an LTHR.
    static let needsThreshold = String(localized: """
        The heart-rate hold needs your FTP and LTHR. Until both are in Settings, these segments \
        ride without it.
        """)

    /// The live status line.
    static func status(_ status: HeartRateHold.Status, band: TargetCorridor.Range?) -> String {
        let bpm = RideFormat.range(band, unit: TargetCorridor.Metric.heartRate.unit, none: "")
        switch status {
        case .settling(let minute):
            return String(localized: "Heart-rate hold starts at minute \(minute) · ERG until then")
        case .holding(let placement, let target):
            return holding(placement, bpm: bpm, target: target)
        case .stepped(let watts, let target, let predicted):
            let step = watts < 0 ? "−\(-watts)" : "+\(watts)"
            if let predicted {
                return String(localized: "\(step) W → \(target) W · heading for \(predicted) bpm")
            }
            return String(localized: "\(step) W → \(target) W")
        case .waiting:
            return String(localized: "Heart-rate hold waits · pedal on")
        case .atFloor(let target):
            return String(localized: "Lowest step reached · \(target) W · ease off if it stays high")
        }
    }

    private static func holding(_ placement: HeartRateHold.Placement?, bpm: String, target: Int) -> String {
        switch placement {
        case .above: return String(localized: "Heart rate above \(bpm) · holding \(target) W")
        case .below: return String(localized: "Heart rate below \(bpm) · holding \(target) W")
        case .inside: return String(localized: "Heart rate in \(bpm) · holding \(target) W")
        case nil: return String(localized: "No heart rate · holding \(target) W")
        }
    }

    /// "Heart-rate hold in interval 3: 125 → 115 W, 2 steps" — one line of the result.
    static func summaryLine(_ summary: HeartRateHold.Summary) -> String {
        let interval = summary.segment + 1
        let watts = "\(summary.startWatts) → \(summary.lastWatts) W"
        return summary.steps == 1
            ? String(localized: "Heart-rate hold in interval \(interval): \(watts), 1 step")
            : String(localized: "Heart-rate hold in interval \(interval): \(watts), \(summary.steps) steps")
    }
}

/// The diagonal hatch of a hold segment in the profile strip.
struct RideHoldHatch: View {
    var color: Color = TargetCorridor.Metric.heartRate.tint

    var body: some View {
        Canvas { context, size in
            var path = Path()
            let gap: CGFloat = 5
            var x = -size.height
            while x < size.width {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += gap
            }
            context.stroke(path, with: .color(color), lineWidth: 1.5)
        }
        .accessibilityHidden(true)
    }
}

/// The live hold line under the cards (issue #936): what the hold does, with "Off". It lights up
/// briefly when the trainer target steps; no haptics.
struct RideHoldBar: View {
    let status: HeartRateHold.Status
    let band: TargetCorridor.Range?
    let switchOff: () -> Void

    @State private var flash = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: CapyTheme.space12) {
            Image(systemName: "heart.fill")
                .foregroundStyle(TargetCorridor.Metric.heartRate.tint)
                .accessibilityHidden(true)
            Text(verbatim: RideHoldText.status(status, band: band))
                .font(.capyLabel)
                .foregroundStyle(CapyTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Off", action: switchOff)
                .buttonStyle(RideBarButtonStyle())
                .accessibilityLabel(Text("Switch heart-rate hold off"))
        }
        .rideBarBackground(flash ? TargetCorridor.Metric.heartRate.tint.opacity(0.2) : CapyTheme.surface)
        .accessibilityElement(children: .contain)
        .onChange(of: steppedTarget) { _, new in
            guard new != nil else { return }
            if reduceMotion {
                flash = true
            } else {
                withAnimation(.easeOut(duration: 0.2)) { flash = true }
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                withAnimation(reduceMotion ? nil : .easeIn(duration: 0.4)) { flash = false }
            }
        }
    }

    private var steppedTarget: Int? {
        if case .stepped(_, let target, _) = status { return target }
        return nil
    }
}

/// "♥ hold · start 125 W" under a hold segment's name in the plan table.
struct RideHoldStartLine: View {
    let segment: RideSegment

    var body: some View {
        Text(RideHoldText.heartTinted(RideHoldText.startLine(segment), color: CapyTheme.muted))
            .font(.capyCaption)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

/// A hold segment's power cell in the plan table: its heart-rate band instead of watts.
struct RideHoldCell: View {
    let segment: RideSegment
    let profile: PowerProfile?

    private var band: String {
        RideHoldText.percentBand(segment, profile: profile) ?? "♥ \(RideHoldText.bpmBand(segment))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(RideHoldText.heartTinted(band, color: CapyTheme.ink))
                .font(.capyLabel.monospacedDigit())
                .fixedSize()
            Text(verbatim: RideHoldText.bpmBand(segment))
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .fixedSize()
        }
    }
}

/// What the hold does, under the plan table that marks it.
struct RideHoldFootnote: View {
    var body: some View {
        Text(RideHoldText.footnote)
            .font(.capyCaption)
            .foregroundStyle(CapyTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}
