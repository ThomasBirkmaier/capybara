import SwiftUI
import CapybaraTraining

/// The quiet hint above the ride's buttons when heart rate and power don't match (issue #468):
/// one sentence, "Apply" and "No". No alert, no sound; `RideSessionView` shows it at most once per
/// segment.
struct RideFormHintBar: View {
    let direction: RideFormAdvisor.Direction
    let onApply: () -> Void
    let onDecline: () -> Void

    var body: some View {
        HStack(spacing: CapyTheme.space12) {
            Image(systemName: direction == .lower ? "heart.fill" : "heart")
                .foregroundStyle(TargetCorridor.Metric.heartRate.tint)
                .accessibilityHidden(true)
            Text(verbatim: Self.text(direction))
                .font(.capyLabel)
                .foregroundStyle(CapyTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("No", action: onDecline)
                .buttonStyle(RideBarButtonStyle())
            Button("Apply", action: onApply)
                .buttonStyle(RideBarButtonStyle(prominent: true))
        }
        .rideBarBackground()
        .accessibilityElement(children: .contain)
    }

    static func text(_ direction: RideFormAdvisor.Direction) -> String {
        let percent = PercentFormat.signed(direction.percent)
        switch direction {
        case .lower: return String(localized: "Heart rate high for this power. Form \(percent)?")
        case .raise: return String(localized: "Heart rate low for this power. Form \(percent)?")
        }
    }
}

/// Issue #852: the heart-rate brake's quiet line above the ride's buttons once it has cut the
/// target: how much, and "Off" to ride the plan again. At its floor it says the heart rate stays
/// high.
struct RideBrakeBar: View {
    let cutWatts: Int
    let atFloor: Bool
    let onSwitchOff: () -> Void

    var body: some View {
        HStack(spacing: CapyTheme.space12) {
            Image(systemName: "heart.fill")
                .foregroundStyle(TargetCorridor.Metric.heartRate.tint)
                .accessibilityHidden(true)
            Text(verbatim: Self.text(cutWatts: cutWatts, atFloor: atFloor))
                .font(.capyLabel)
                .foregroundStyle(CapyTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Off", action: onSwitchOff)
                .buttonStyle(RideBarButtonStyle())
                .accessibilityLabel(Text("Switch the heart-rate brake off"))
        }
        .rideBarBackground()
        .accessibilityElement(children: .contain)
    }

    static func text(cutWatts: Int, atFloor: Bool) -> String {
        let watts = RideFormText.signedWatts(cutWatts)
        return atFloor
            ? String(localized: "Heart rate stays high at \(watts). Drink, cool down or ease off.")
            : String(localized: "Heart-rate brake: \(watts) while the heart rate is high")
    }
}

enum RideFormText {
    /// "−10 W", "0 W", "+5 W".
    static func signedWatts(_ watts: Int) -> String {
        watts < 0 ? "\u{2212}\(-watts) W" : watts == 0 ? "0 W" : "+\(watts) W"
    }

    /// The result's lines for the changes taken during the ride: each form change and each move of
    /// the efforts by hand (issue #1144), the heart-rate brake once per segment (issue #852) and the
    /// heart-rate hold once per hold segment (#936; `planned` is the plan without
    /// steps, `TrainingDay.rideSegmentsBeforeBrake`).
    static func lines(_ changes: [RideFormChange], planned: [RideSegment] = []) -> [String] {
        let form = changes.filter { !$0.isBrakeStep }.map { change($0) }
        let holdSegments = HeartRateControl.holdSegments(planned)
        let hold = HeartRateHold.summaries(changes, planned: planned).map(RideHoldText.summaryLine)
        let brake = HeartRateBrake.summaries(changes, holdSegments: holdSegments).compactMap { summary -> String? in
            guard summary.lowestWatts < 0 else { return nil }
            let lowest = signedWatts(summary.lowestWatts), last = signedWatts(summary.lastWatts)
            let interval = summary.segment + 1
            return String(localized: "Heart-rate brake in interval \(interval): down to \(lowest), at the end \(last)")
        }
        return form + brake + hold
    }

    /// "Form −5 % during the ride, from 24:10", "Efforts −10 % by hand, from 24:10"
    static func change(_ change: RideFormChange) -> String {
        if let efforts = change.effortPercent {
            let time = RideFormat.clock(change.second)
            return efforts == 0
                ? String(localized: "Efforts back to the plan, from \(time)")
                : String(localized: "Efforts \(PercentFormat.signed(efforts)) by hand, from \(time)")
        }
        let percent = PercentFormat.signed(change.percent)
        return String(localized: "Form \(percent) during the ride, from \(RideFormat.clock(change.second))")
    }
}
