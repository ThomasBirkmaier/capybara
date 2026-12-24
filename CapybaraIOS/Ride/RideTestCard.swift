import SwiftUI
import CapybaraTraining

/// The RPO 1-12 test after a ride (issue #946): the two efforts, the FTP they give against the FTP
/// the ride started with, "RPO 12" minute by minute, the hints or the reason the test isn't valid,
/// and "Apply". Applying changes the power profile (Progress › Bike); nothing changes without a tap.
/// Shown by `RiddenRidePage` above the activity cards for a ride `RecordPowerTest` recognises.
struct RideTestCard: View {
    let evaluation: RecordPowerTest.Evaluation
    /// The FTP is in the profile from this ride on.
    let isApplied: Bool
    /// "Apply" is offered: the own ride, the profile not newer than the ride, not applied yet.
    let canApply: Bool
    let onApply: () -> Void

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                HStack {
                    Text("FTP test · RPO 1-12")
                        .font(.capyCardTitle)
                        .foregroundStyle(CapyTheme.ink)
                    Spacer(minLength: CapyTheme.space8)
                    if evaluation.failure != nil {
                        // System red is a fill: as text on its wash it reaches only 3:1 in light mode.
                        CapyTag(label: RideTestText.status(evaluation), fill: CapyTheme.destructive)
                    } else {
                        CapyTag(label: RideTestText.status(evaluation), tint: statusTint)
                    }
                }
                efforts
                if let ftp = evaluation.ftp {
                    ftpLine(ftp)
                }
                if !evaluation.minutes.isEmpty {
                    minutesChart
                }
                if let failure = evaluation.failure {
                    band(String(localized: "Test not valid"), RideTestText.detail(failure), tint: CapyTheme.destructive)
                }
                ForEach(Array(evaluation.hints.prefix(3).enumerated()), id: \.offset) { _, hint in
                    band(RideTestText.title(hint), RideTestText.detail(hint), tint: CapyTheme.caution)
                }
                Text(verbatim: RideTestText.info(evaluation))
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                footer
            }
        }
    }

    private var statusTint: Color {
        evaluation.hints.isEmpty ? CapyTheme.success : CapyTheme.cautionText
    }

    private var efforts: some View {
        HStack(spacing: CapyTheme.space8) {
            tile(evaluation.oneMinute, label: String(localized: "RPO 1 · 1 min"))
            tile(evaluation.twelveMinutes, label: String(localized: "RPO 12 · 12 min"))
        }
    }

    private func tile(_ watts: Int, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ValueUnitText("\(watts)", unit: "W", size: .prominent)
            Text(label)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(CapyTheme.space12)
        .background(
            RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous).fill(CapyTheme.surfaceRaised)
        )
        .accessibilityElement(children: .combine)
    }

    private func ftpLine(_ ftp: Int) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.space4) {
            HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                ValueUnitText("\(ftp)", unit: "W", size: .large)
                if let change = evaluation.changePercent {
                    CapyTag(
                        label: change >= 0 ? "+\(change)\u{00A0}%" : "\(change)\u{00A0}%",
                        tint: change >= 0 ? CapyTheme.success : CapyTheme.cautionText
                    )
                }
            }
            Text(verbatim: RideTestText.ftpDetail(evaluation))
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
        }
        .accessibilityElement(children: .combine)
    }

    /// "RPO 12" minute by minute against its mean (issue #957): the minutes in the ride color, a
    /// fast start in the caution yellow, a fade grey.
    private var minutesChart: some View {
        let minutes = evaluation.minutes
        let mean = Double(evaluation.twelveMinutes)
        let top = Double(minutes.max() ?? 1) * 1.04
        let bottom = Double(minutes.min() ?? 0) * 0.8
        let span = max(top - bottom, 1)
        return VStack(alignment: .leading, spacing: CapyTheme.space4) {
            Text("RPO 12 per minute")
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
            GeometryReader { proxy in
                ZStack(alignment: .bottomLeading) {
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(Array(minutes.enumerated()), id: \.offset) { _, watts in
                            UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
                                .fill(barTint(Double(watts), mean: mean))
                                .frame(height: max(2, proxy.size.height * (Double(watts) - bottom) / span))
                        }
                    }
                    Rectangle()
                        .fill(CapyTheme.muted)
                        .frame(height: 1)
                        .offset(y: -proxy.size.height * max(0, mean - bottom) / span)
                }
            }
            .frame(height: 56)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("RPO 12 per minute"))
        .accessibilityValue(Text(verbatim: minutes.map { "\($0) W" }.joined(separator: ", ")))
    }

    private func barTint(_ watts: Double, mean: Double) -> Color {
        if watts > mean * 1.1 { return CapyTheme.caution }
        if watts < mean * 0.96 { return CapyTheme.faint }
        return CapyTheme.ride.opacity(0.68)
    }

    private func band(_ title: String, _ message: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.capyLabel.weight(.semibold))
                // Caution and system red are fills; their titles need a text color (≥ 4.5:1).
                .foregroundStyle(tint == CapyTheme.caution ? CapyTheme.cautionText : CapyTheme.ink)
            Text(message)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(CapyTheme.space12)
        .background(
            RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous).fill(tint.opacity(0.10))
        )
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var footer: some View {
        if isApplied, let ftp = evaluation.ftp {
            Label(String(localized: "Applied: your FTP is \(ftp) W from this ride on."), systemImage: "checkmark")
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.success)
        } else if canApply, let ftp = evaluation.ftp {
            Button(action: onApply) {
                Text("Apply \(ftp) W")
                    .font(.capyCardTitle)
            }
            .buttonStyle(PrimaryTintButtonStyle(expands: true))
            Text("Applying updates your power profile; zones and templates follow.")
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
        }
    }
}

enum RideTestText {
    static func status(_ evaluation: RecordPowerTest.Evaluation) -> String {
        if evaluation.failure != nil { return String(localized: "Not valid") }
        switch evaluation.hints.count {
        case 0: return String(localized: "Valid")
        case 1: return String(localized: "1 hint")
        default: return String(localized: "\(evaluation.hints.count) hints")
        }
    }

    /// "FTP · when you started 190 W · RPO 12 − 5 % of RPO 1"
    static func ftpDetail(_ evaluation: RecordPowerTest.Evaluation) -> String {
        guard let start = evaluation.startFTP else { return String(localized: "FTP · RPO 12 − 5 % of RPO 1") }
        return String(localized: "FTP · \(start) W when you started · RPO 12 − 5 % of RPO 1")
    }

    /// Heart rate and the two-point critical power, information only.
    static func info(_ evaluation: RecordPowerTest.Evaluation) -> String {
        let kilojoules = (Double(evaluation.wPrime) / 1_000).formatted(.number.precision(.fractionLength(1)))
        let critical = String(
            localized: "Two-point CP \(evaluation.criticalPower) W, W′ \(kilojoules) kJ, for information only."
        )
        guard let heartRate = evaluation.lastMinutesHeartRate else { return critical }
        return String(localized: "Heart rate in the last 8 min: \(heartRate) bpm, usually a little above your LTHR. ")
            + critical
    }

    static func name(_ effort: RecordPowerTest.Effort) -> String {
        switch effort {
        case .oneMinute: return "RPO 1"
        case .twelveMinutes: return "RPO 12"
        }
    }

    static func detail(_ failure: RecordPowerTest.Failure) -> String {
        switch failure {
        case let .tooShort(effort, seconds):
            return String(localized: "\(name(effort)) ran only \(seconds) s. Ride the test again on a fresh day.")
        case .missingPower(let effort):
            return String(localized: "\(name(effort)) lacks power for more than 5 % of its time.")
        case .erg(let effort):
            return String(localized: "\(name(effort)) ran in ERG mode, so the trainer set the power, not you.")
        case .paused(let effort):
            return String(localized: "The ride was paused during \(name(effort)).")
        case .stopped(let seconds):
            return String(localized: "RPO 12 stood at 0 W for \(seconds) s in a row.")
        case .notAllOut:
            return String(localized: "RPO 1 was at most 20 % above RPO 12, so the minute was not all-out.")
        case let .hardRecovery(watts, startFTP):
            return String(
                localized: "The recovery averaged \(watts) W, more than 70 % of your FTP of \(startFTP) W."
            )
        }
    }

    static func title(_ hint: RecordPowerTest.Hint) -> String {
        switch hint {
        case .startedTooHard: return String(localized: "Started too hard")
        case .powerLeftOver: return String(localized: "Power left over")
        case .minuteNotFromStart: return String(localized: "Minute not all-out from the start")
        case .farFromFTP: return String(localized: "Far from your FTP")
        case .effortsDontFit: return String(localized: "Efforts don't fit")
        case .otherPowerSource: return String(localized: "Other power source")
        }
    }

    static func detail(_ hint: RecordPowerTest.Hint) -> String {
        switch hint {
        case .startedTooHard:
            return String(localized: "RPO 12 faded after a fast start. Your FTP is probably a little higher.")
        case .powerLeftOver:
            return String(localized: "RPO 12 ended strongest. Your FTP is probably higher; repeat the test.")
        case .minuteNotFromStart:
            return String(localized: "The last 15 s of RPO 1 were stronger than the first 15 s.")
        case let .farFromFTP(percent, startFTP):
            let signed = percent > 0 ? "+\(percent)" : "\(percent)"
            return String(
                localized: "\(signed) % against your FTP of \(startFTP) W when you started. Check before applying."
            )
        case .effortsDontFit:
            return String(localized: "RPO 1 and RPO 12 are unusually far apart or close together.")
        case .otherPowerSource(let source):
            return source == .pedals
                ? String(localized: "Power came from the pedals, most of your rides use the trainer's.")
                : String(localized: "Power came from the trainer, most of your rides use the pedals'.")
        }
    }
}
